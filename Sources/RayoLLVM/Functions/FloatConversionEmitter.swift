import LLVM
import RayoCheckedModule
import RayoSource

/// Emits the conversions from and to the floating-point types. Each rounds as IEEE 754 says, so it gives the same bits
/// in every build. One from a float to an integer panics in every build on a value that the integer type can't hold,
/// and so never reaches LLVM's undefined cases.
struct FloatConversionEmitter {
    private let types: LLVMTypes
    /// The function's panics, which a conversion emits where it fails.
    private let panics: PanicEmitter

    init(types: consuming LLVMTypes, panics: consuming PanicEmitter) {
        self.types = types
        self.panics = panics
    }

    /// Emits the conversion of `value`, a number of type `source`, to `target`, at the builder's position, and returns
    /// the converted value. At least one of the two is a floating-point type. A conversion to an integer leaves the
    /// builder in a new block.
    func emit(
        _ value: consuming AnyValue,
        from source: borrowing ScalarType,
        to target: borrowing ScalarType,
        at range: borrowing SourceLocation,
        in program: borrowing ModuleEmitter,
    ) -> AnyValue {
        // An integer rounds to the nearest float.
        guard source.isFloatingPoint else {
            return fromInteger(value, of: source, to: target, with: program.builder).anyValue
        }

        // Read any other value as a float, and convert it to the other kind of number or to the other width.
        guard let float = FloatValue(value) else {
            preconditionFailure("a value of a floating-point type is held as an LLVM float")
        }
        guard target.isFloatingPoint else {
            return toInteger(float, from: source, to: target, at: range, in: program).anyValue
        }
        return resize(float, from: source, to: target, with: program.builder).anyValue
    }

    /// Emits the float of type `target` nearest to `value`, an integer of type `source`, or the even one of two as
    /// near.
    private func fromInteger(
        _ value: borrowing AnyValue,
        of source: borrowing ScalarType,
        to target: borrowing ScalarType,
        with builder: borrowing Builder,
    ) -> FloatValue {
        // Read the value as an integer of its type's format.
        let format = types.format(of: source)
        let integer = format.value(copy value)

        // Convert it as its signedness reads it.
        let type = types.floatType(of: target)
        return switch format.signedness {
        case .signed:
            builder.convertSigned(integer, to: type)
        case .unsigned:
            builder.convertUnsigned(integer, to: type)
        }
    }

    /// Emits `value`, a float of type `source`, as a float of type `target`. A wider type keeps the value, and a
    /// narrower one rounds it to nearest, or to an infinity past its range.
    private func resize(
        _ value: borrowing FloatValue,
        from source: borrowing ScalarType,
        to target: borrowing ScalarType,
        with builder: borrowing Builder,
    ) -> FloatValue {
        if target.bitWidth > source.bitWidth {
            builder.extend(value, to: types.floatType(of: target))
        } else if target.bitWidth < source.bitWidth {
            builder.truncate(value, to: types.floatType(of: target))
        } else {
            copy value
        }
    }

    /// Emits `value`, a float of type `source`, rounded toward zero to an integer of type `target`. A NaN panics, and
    /// so does a value whose integer part `target` can't hold.
    private func toInteger(
        _ value: borrowing FloatValue,
        from source: borrowing ScalarType,
        to target: borrowing ScalarType,
        at range: borrowing SourceLocation,
        in program: borrowing ModuleEmitter,
    ) -> IntValue {
        // Only a NaN isn't equal to itself. It is told apart first, since every ordering with one fails.
        let isNaN = program.builder.compare(.notEqual, value, value)
        panics.panic(if: isNaN, .conversionOfNaN, at: range, in: program)

        // LLVM leaves the conversion of a value past either limit undefined, so it panics too.
        let limits = limits(of: target, in: source)
        let type = types.floatType(of: source)
        let isBelow = program.builder.compare(limits.below, value, type.constant(limits.lower))
        let isAbove = program.builder.compare(.greaterEqual, value, type.constant(limits.upper))
        panics.panic(if: program.builder.or(isBelow, isAbove), .conversionOutOfRange, at: range, in: program)

        // Round any other toward zero.
        let format = types.format(of: target)
        return switch format.signedness {
        case .signed:
            program.builder.roundToSigned(value, to: format.type)
        case .unsigned:
            program.builder.roundToUnsigned(value, to: format.type)
        }
    }

    /// The limits past which a float of type `source` has an integer part that `target`, an integer type, can't hold,
    /// each of which `source` holds exactly: a value fails where `below` holds of it and `lower`, and where it is
    /// `upper` or more.
    private func limits(
        of target: borrowing ScalarType,
        in source: borrowing ScalarType,
    ) -> (below: FloatPredicate, lower: Double, upper: Double) {
        guard let values = target.literalRange else {
            preconditionFailure("only an integer type has limits")
        }

        // The upper limit is a power of 2, one more than the type's greatest value.
        let upper = Double(values.upperBound + 1)

        // A value rounds up to the type's least one from just above the integer below it. Where `source` can't hold
        // that integer, it holds nothing between it and the least value either.
        let belowLeast = values.lowerBound - 1
        return if holdsExactly(belowLeast, in: source) {
            (.lessEqual, Double(belowLeast), upper)
        } else {
            (.less, Double(values.lowerBound), upper)
        }
    }

    /// Whether a value of `type`, a floating-point type, can be `integer`.
    private func holdsExactly(_ integer: consuming Int128, in type: borrowing ScalarType) -> Bool {
        type.bitWidth == 32 ? Float(exactly: integer) != nil : Double(exactly: integer) != nil
    }
}
