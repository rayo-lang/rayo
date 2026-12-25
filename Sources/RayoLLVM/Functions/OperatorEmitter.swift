import LLVM
import RayoCheckedModule
import RayoIR
import RayoSource

/// Emits the IR's operators on scalar values into a function, those on integers and Bools each in its operands' number
/// format, its comparisons of pointers, and the conversions between the number types. Integer operations panic or wrap
/// where Rayo says they do, and so never reach LLVM's undefined cases.
struct OperatorEmitter {
    private let types: LLVMTypes
    /// The function's panics, which an operation emits where it fails.
    private let panics: PanicEmitter
    private let floats = FloatOperatorEmitter()
    private let floatConversions: FloatConversionEmitter

    init(types: consuming LLVMTypes, panics: consuming PanicEmitter) {
        floatConversions = FloatConversionEmitter(types: copy types, panics: copy panics)
        self.types = types
        self.panics = panics
    }

    /// Emits `op` on `operand`, a value of `type`, at the builder's position and returns its value. An operator that
    /// can panic leaves the builder in a new block. `op` must take an operand of `type`.
    func emit(
        _ op: borrowing CheckedUnaryOperator,
        on operand: consuming AnyValue,
        of type: consuming RayoType,
        at range: borrowing SourceLocation,
        in program: borrowing ModuleEmitter
    ) -> AnyValue {
        // A float has operators of its own.
        if type.isFloatingPoint {
            return floats.emit(op, on: operand, with: program.builder)
        }

        // Read any other operand as an integer of its type's format.
        let format = format(of: type)
        let value = format.value(operand)

        // Emit the operator on it.
        return switch op {
        // Negation subtracts a signed integer from 0, so it overflows only for the most negative value.
        case .negate:
            emitArithmetic(.subtract, format, format.constant(0), value, at: range, in: program).anyValue

        // `!` flips a Bool's one bit.
        case .not:
            program.builder.xor(value, format.constant(1)).anyValue
        }
    }

    /// Emits `left op right`, two values of `type`, at the builder's position and returns its value. An operator that
    /// can panic leaves the builder in a new block. `op` must take operands of `type`.
    func emit(
        _ op: consuming CheckedBinaryOperator,
        _ left: consuming AnyValue,
        _ right: consuming AnyValue,
        of type: consuming RayoType,
        at range: borrowing SourceLocation,
        in program: borrowing ModuleEmitter
    ) -> AnyValue {
        // Two pointers compare by their addresses, and no other operator takes them.
        if case .pointer = type {
            return compareAddresses(op, left, right, with: program.builder)
        }

        // Floats have operators of their own.
        if type.isFloatingPoint {
            return floats.emit(op, left, right, with: program.builder)
        }

        // Read any other operands as integers of their type's format.
        let format = format(of: type)
        let (left, right) = (format.value(left), format.value(right))

        // Emit the operator on them.
        return switch op {
        // Arithmetic panics where Rayo says it does.
        case .arithmetic(.add):
            emitArithmetic(.add, format, left, right, at: range, in: program).anyValue
        case .arithmetic(.subtract):
            emitArithmetic(.subtract, format, left, right, at: range, in: program).anyValue
        case .arithmetic(.multiply):
            emitArithmetic(.multiply, format, left, right, at: range, in: program).anyValue
        case .arithmetic(.divide):
            emitDivision(format, left, right, at: range, in: program).anyValue
        case .arithmetic(.remainder):
            emitRemainder(format, left, right, at: range, in: program).anyValue

        // A comparison orders its operands as their signedness says, and a Bool compares as its bit.
        case .comparison(.equal):
            compare(.equal, left, right, with: program.builder)
        case .comparison(.notEqual):
            compare(.notEqual, left, right, with: program.builder)
        case .comparison(.less):
            compare(format.signedness.less, left, right, with: program.builder)
        case .comparison(.lessEqual):
            compare(format.signedness.lessEqual, left, right, with: program.builder)
        case .comparison(.greater):
            compare(format.signedness.greater, left, right, with: program.builder)
        case .comparison(.greaterEqual):
            compare(format.signedness.greaterEqual, left, right, with: program.builder)
        }
    }

    /// Emits the conversion of `value`, a number of type `source`, to the number type `target`, at the builder's
    /// position, and returns the converted value. A conversion between integer types keeps the low bits of the value
    /// that `target` holds, and panics where the build checks overflow and `target` can't hold the value. A conversion
    /// that can panic leaves the builder in a new block.
    func emitConversion(
        of value: consuming AnyValue,
        from source: consuming ScalarType,
        to target: consuming ScalarType,
        at range: consuming SourceLocation,
        in program: borrowing ModuleEmitter
    ) -> AnyValue {
        // A float converts in ways of its own, and so does an integer that becomes one.
        if source.isFloatingPoint || target.isFloatingPoint {
            return floatConversions.emit(value, from: source, to: target, at: range, in: program)
        }

        // Read any other value as an integer of its type's format.
        let from = types.format(of: source)
        let to = types.format(of: target)
        let integer = from.value(copy value)

        // Two types of one format hold the same values, so the value is kept as it is.
        guard from != to else {
            return value
        }

        // Between any other two, the conversion keeps the low bits that `target` holds.
        let converted = resize(integer, from: from, to: to, with: program.builder)

        // A value that `target` can't hold panics where the build checks overflow. A type that holds every value of the
        // source loses none.
        if program.build.checksOverflow && !target.holdsEveryValue(of: source) {
            let isLost = emitLoss(of: integer, from: from, in: converted, to: to, with: program.builder)
            panics.panic(if: isLost, .overflow, at: range, in: program)
        }
        return converted.anyValue
    }

    /// Emits whether `converted`, `value` converted from format `from` to format `to`, lost the value: where
    /// converting it back changes it, or, between a signed and an unsigned format, where the signed one of the two is
    /// negative, since the unsigned format reads that value's bits as a large value.
    private func emitLoss(
        of value: consuming IntValue,
        from: consuming NumberFormat,
        in converted: consuming IntValue,
        to: consuming NumberFormat,
        with builder: borrowing Builder
    ) -> Condition {
        // Between formats of one signedness, the value is lost only where converting it back changes it.
        let back = resize(copy converted, from: copy to, to: copy from, with: builder)
        let changed = builder.compare(.notEqual, back, value)
        guard from.signedness != to.signedness else {
            return changed
        }

        // Between a signed and an unsigned one, it is lost too where the signed one of `value` and `converted` is
        // negative.
        let (signed, signedFormat) = from.signedness == .signed ? (value, from) : (converted, to)
        let isNegative = builder.compare(.signedLess, signed, signedFormat.constant(0))
        return builder.or(changed, isNegative)
    }

    /// The number format of `type`, which must be a scalar type.
    private func format(of type: consuming RayoType) -> NumberFormat {
        // Checking gives an operator only scalars and pointers, and `emit` compares pointers before it asks this.
        guard case .scalar(let scalar) = type else {
            preconditionFailure("the IR gives an operator a \(type)")
        }
        return types.format(of: scalar)
    }

    /// `value`, of format `from`, as an integer of format `to`: its low bits where `to` is narrower, and where it is
    /// wider, the value padded with zeros or, where `from` is signed, with copies of its sign.
    private func resize(
        _ value: consuming IntValue,
        from: consuming NumberFormat,
        to: consuming NumberFormat,
        with builder: borrowing Builder
    ) -> IntValue {
        // A narrower integer keeps the low bits, and one of the same width every bit.
        let (fromWidth, toWidth) = (from.type.bitWidth, to.type.bitWidth)
        if toWidth < fromWidth {
            return builder.truncate(value, to: to.type)
        }
        if toWidth == fromWidth {
            return value
        }

        // A wider one keeps the value, as the format it comes from reads it.
        return switch from.signedness {
        case .signed:
            builder.signExtend(value, to: to.type)
        case .unsigned:
            builder.zeroExtend(value, to: to.type)
        }
    }

    /// Emits `left op right` on two integers of `format`, which panics on overflow where the build checks it, and
    /// wraps elsewhere.
    private func emitArithmetic(
        _ op: borrowing OverflowingOperation,
        _ format: borrowing NumberFormat,
        _ left: consuming IntValue,
        _ right: consuming IntValue,
        at range: borrowing SourceLocation,
        in program: borrowing ModuleEmitter,
    ) -> IntValue {
        // Where overflow isn't checked, the plain instruction wraps.
        guard program.build.checksOverflow else {
            return emitWrapping(op, left, right, with: program.builder)
        }

        // Where it is, the intrinsic for the operands' signedness flags an overflow beside the result, and an
        // overflow panics. The intrinsic returns a pair of an integer and a Bool, so its call always gives one.
        let name = op.intrinsicName(for: format.signedness)
        let intrinsic = program.module.intrinsic(named: name, overloadedOn: format.type)
        let call = program.builder.call(intrinsic, [left, right])!
        let pair = AggregateValue(call)!
        let overflowed = Condition(program.builder.extractValue(from: pair, at: 1))!
        panics.panic(if: overflowed, .overflow, at: range, in: program)
        return format.value(program.builder.extractValue(from: pair, at: 0))
    }

    private func emitWrapping(
        _ op: borrowing OverflowingOperation,
        _ left: borrowing IntValue,
        _ right: borrowing IntValue,
        with builder: borrowing Builder
    ) -> IntValue {
        switch op {
        case .add:
            builder.add(left, right)
        case .subtract:
            builder.subtract(left, right)
        case .multiply:
            builder.multiply(left, right)
        }
    }

    /// Emits `left / right` on two integers of `format`, which panics on a zero divisor.
    private func emitDivision(
        _ format: borrowing NumberFormat,
        _ left: borrowing IntValue,
        _ right: borrowing IntValue,
        at range: borrowing SourceLocation,
        in program: borrowing ModuleEmitter,
    ) -> IntValue {
        // LLVM leaves a division by zero undefined, so it panics first.
        panic(ifZero: right, of: format, .divisionByZero, at: range, in: program)

        // No unsigned quotient overflows.
        guard format.signedness == .signed else {
            return program.builder.unsignedDivide(left, right)
        }
        return emitSignedDivision(format, left, right, at: range, in: program)
    }

    /// Emits `left / right` on two signed integers of `format`, whose divisor isn't zero, which panics on the most
    /// negative value divided by -1 where the build checks overflow; elsewhere, that quotient wraps.
    private func emitSignedDivision(
        _ format: borrowing NumberFormat,
        _ left: borrowing IntValue,
        _ right: borrowing IntValue,
        at range: borrowing SourceLocation,
        in program: borrowing ModuleEmitter,
    ) -> IntValue {
        // Only a division by -1 can overflow.
        let isMinusOne = program.builder.compare(.equal, right, format.constant(-1))

        // Where overflow is checked, the most negative value divided by -1, the one quotient that overflows, panics.
        if program.build.checksOverflow {
            let isMin = program.builder.compare(.equal, left, mostNegative(of: format))
            panics.panic(if: program.builder.and(isMin, isMinusOne), .overflow, at: range, in: program)
        }

        // LLVM leaves that quotient undefined, so divide by -1 as by 1 and negate, which wraps the most negative value
        // to itself.
        let divisor = selectDivisor(right, of: format, replacingMinusOne: isMinusOne, with: program.builder)
        let quotient = program.builder.signedDivide(left, divisor)
        let negated = program.builder.subtract(format.constant(0), quotient)
        return program.builder.select(isMinusOne, negated, quotient)
    }

    /// Emits `left % right` on two integers of `format`, which panics on a zero divisor.
    private func emitRemainder(
        _ format: borrowing NumberFormat,
        _ left: borrowing IntValue,
        _ right: borrowing IntValue,
        at range: borrowing SourceLocation,
        in program: borrowing ModuleEmitter,
    ) -> IntValue {
        // LLVM leaves a remainder by zero undefined, so it panics first.
        panic(ifZero: right, of: format, .remainderByZero, at: range, in: program)

        // LLVM defines every other unsigned remainder.
        guard format.signedness == .signed else {
            return program.builder.unsignedRemainder(left, right)
        }

        // Every remainder by -1 is 0, but LLVM leaves the most negative value's undefined, so a divisor of -1 becomes
        // 1.
        let isMinusOne = program.builder.compare(.equal, right, format.constant(-1))
        let divisor = selectDivisor(right, of: format, replacingMinusOne: isMinusOne, with: program.builder)
        return program.builder.signedRemainder(left, divisor)
    }

    /// The most negative value of `format`, a signed format: its top bit alone.
    private func mostNegative(of format: borrowing NumberFormat) -> IntValue {
        format.constant(-(Int128(1) << (format.type.bitWidth - 1)))
    }

    /// Emits a divisor that is 1 where `isMinusOne` holds, and `right` elsewhere.
    private func selectDivisor(
        _ right: borrowing IntValue,
        of format: borrowing NumberFormat,
        replacingMinusOne isMinusOne: borrowing Condition,
        with builder: borrowing Builder,
    ) -> IntValue {
        builder.select(isMinusOne, format.constant(1), right)
    }

    /// Emits the comparison of `left` and `right` for `predicate`, and returns the Bool it gives.
    private func compare(
        _ predicate: borrowing IntegerPredicate,
        _ left: borrowing IntValue,
        _ right: borrowing IntValue,
        with builder: borrowing Builder
    ) -> AnyValue {
        builder.compare(predicate, left, right).anyValue
    }

    /// Emits `left op right` on two pointers, which `==` and `!=` compare by their addresses, and returns the Bool it
    /// gives.
    private func compareAddresses(
        _ op: consuming CheckedBinaryOperator,
        _ left: consuming AnyValue,
        _ right: consuming AnyValue,
        with builder: borrowing Builder
    ) -> AnyValue {
        // Read the operands as pointers.
        guard let left = PointerValue(left), let right = PointerValue(right) else {
            preconditionFailure("a value of a pointer type is an LLVM pointer")
        }

        // Compare their addresses as the operator says.
        let predicate: IntegerPredicate = switch op {
        case .comparison(.equal):
            .equal
        case .comparison(.notEqual):
            .notEqual
        case .arithmetic, .comparison:
            preconditionFailure("checking lets only '==' and '!=' take pointers, not '\(op)'")
        }
        return builder.compare(predicate, left, right).anyValue
    }

    /// Branches to a panic for `reason` where `value`, of `format`, is zero, and continues in a new block otherwise.
    private func panic(
        ifZero value: borrowing IntValue,
        of format: borrowing NumberFormat,
        _ reason: borrowing PanicReason,
        at range: borrowing SourceLocation,
        in program: borrowing ModuleEmitter
    ) {
        let isZero = program.builder.compare(.equal, value, format.constant(0))
        panics.panic(if: isZero, reason, at: range, in: program)
    }
}

/// An integer operation that can overflow.
private enum OverflowingOperation: String {
    case add
    case subtract = "sub"
    case multiply = "mul"

    /// The intrinsic that computes the operation on integers of `signedness`, and reports whether it overflowed.
    func intrinsicName(for signedness: borrowing Signedness) -> String {
        let prefix = switch signedness {
        case .signed:
            "s"
        case .unsigned:
            "u"
        }
        return "llvm.\(prefix)\(rawValue).with.overflow"
    }
}
