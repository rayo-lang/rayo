import RayoCheckedModule
import RayoDiagnostics
import RayoSource
import RayoSyntax

/// A value with no type of its own until one settles it: a number literal, or a negation or arithmetic on untyped
/// values.
indirect enum UntypedValue {
    /// An integer's magnitude and sign before the checker chooses its type.
    case integer(magnitude: IntegerMagnitude, isNegative: Bool, range: SourceLocation)
    /// A float literal's digits, as the source writes them, and its sign. They round once, to the type that the literal
    /// settles to.
    case float(digits: String, isNegative: Bool, range: SourceLocation)
    /// `-operand`.
    case negation(UntypedValue, range: SourceLocation)
    /// `left op right`.
    case arithmetic(ArithmeticOperator, UntypedValue, UntypedValue, range: SourceLocation)

    var range: SourceLocation {
        switch self {
        case .integer(_, _, let range),
            .float(_, _, let range),
            .negation(_, let range),
            .arithmetic(_, _, _, let range):
            range
        }
    }

    /// Applies the sign before checking the type's limits so values such as `-128` fit in `Int8`.
    func negated(at range: SourceLocation) -> UntypedValue {
        switch self {
        case .integer(let magnitude, let isNegative, _):
            .integer(magnitude: magnitude, isNegative: !isNegative, range: range)
        case .float(let digits, let isNegative, _):
            .float(digits: digits, isNegative: !isNegative, range: range)
        case .negation,
            .arithmetic:
            .negation(self, range: range)
        }
    }

    /// The first float literal in the value, which keeps it from being an integer, or nil where it holds none.
    private var firstFloatLiteral: SourceLocation? {
        switch self {
        case .integer:
            nil
        case .float(_, _, let range):
            range
        case .negation(let operand, _):
            operand.firstFloatLiteral
        case .arithmetic(_, let left, let right, _):
            left.firstFloatLiteral ?? right.firstFloatLiteral
        }
    }

    /// The type the value settles to where nothing else gives it one: `Double` where a float literal is part of it.
    private var settledDefault: ScalarType {
        firstFloatLiteral == nil ? .int : .double
    }

    /// Whether `type` holds the value of each literal in the value.
    private func literalsFit(in type: ScalarType) -> Bool {
        switch self {
        case .integer(let magnitude, _, _) where type.isFloatingPoint:
            Self.rounded(magnitude.description, isNegative: false, to: type) != nil
        case .integer(let magnitude, let isNegative, _):
            Self.value(magnitude, isNegative: isNegative, in: type) != nil
        case .float(let digits, _, _):
            Self.rounded(digits, isNegative: false, to: type) != nil
        case .negation(let operand, _):
            operand.literalsFit(in: type)
        case .arithmetic(_, let left, let right, _):
            left.literalsFit(in: type) && right.literalsFit(in: type)
        }
    }

    /// Whether every operator in the value takes operands of `type`.
    private func operatorsTake(_ type: borrowing RayoType) -> Bool {
        switch self {
        case .integer,
            .float:
            true
        // Only a signed type has `-`.
        case .negation(let operand, _):
            type.isSigned && operand.operatorsTake(type)
        case .arithmetic(let op, let left, let right, _):
            op.operands.includes(type) && left.operatorsTake(type) && right.operatorsTake(type)
        }
    }

    /// The value of the integer literal of `magnitude`, negated where `isNegative`, or nil where `type` isn't an
    /// integer type that holds it.
    private static func value(
        _ magnitude: consuming IntegerMagnitude,
        isNegative: consuming Bool,
        in type: borrowing ScalarType,
    ) -> Int128? {
        // No integer type is wider than 64 bits.
        guard case .narrow(let bits) = magnitude, let values = type.literalRange else {
            return nil
        }

        // The sign counts, so `-128` fits in an `Int8`.
        let value = isNegative ? -Int128(bits) : Int128(bits)
        return values.contains(value) ? value : nil
    }

    /// The value that `digits` write, negated where `isNegative` and rounded once to `type`, a floating-point type, or
    /// nil where it would round to infinity.
    private static func rounded(
        _ digits: borrowing String,
        isNegative: consuming Bool,
        to type: borrowing ScalarType,
    ) -> Double? {
        // Round straight to the type. A value that went through a Double on its way to a Float would round twice.
        let magnitude = if type.bitWidth == 32 {
            Float(copy digits).map { Double($0) }
        } else {
            Double(copy digits)
        }
        guard let magnitude, magnitude.isFinite else {
            return nil
        }
        return isNegative ? -magnitude : magnitude
    }

    /// Settles the value to `type`, a number type that takes its literals, reporting each literal whose value `type`
    /// can't hold. An error names `type` as `typeName`.
    func settled(to type: RayoType, named typeName: TypeName, reporting errors: ErrorList) -> CheckedExpr? {
        switch self {
        // An integer literal is a float too, rounded as one written with a fraction is.
        case .integer(let magnitude, let isNegative, let range) where type.isFloatingPoint:
            Self.float(
                magnitude.description,
                isNegative: isNegative,
                as: type,
                named: typeName,
                at: range,
                reporting: errors,
            )

        // Any other literal keeps its value, if the type holds it.
        case .integer(let magnitude, let isNegative, let range):
            Self.literal(magnitude, isNegative: isNegative, as: type, named: typeName, at: range, reporting: errors)
        case .float(let digits, let isNegative, let range):
            Self.float(digits, isNegative: isNegative, as: type, named: typeName, at: range, reporting: errors)

        // A negation's operand settles to the negation's type, which must be signed.
        case .negation(let operand, let range):
            Self.negation(operand, as: type, named: typeName, at: range, reporting: errors)

        // Both operands settle to the operator's type.
        case .arithmetic(let op, let left, let right, let range):
            Self.arithmetic(op, left, right, as: type, named: typeName, at: range, reporting: errors)
        }
    }

    /// Settles the integer literal of `magnitude`, negated where `isNegative`, which the source gives at `range`, to
    /// `type`, reporting it where `type` can't hold its value.
    private static func literal(
        _ magnitude: consuming IntegerMagnitude,
        isNegative: consuming Bool,
        as type: consuming RayoType,
        named typeName: consuming TypeName,
        at range: consuming SourceLocation,
        reporting errors: borrowing ErrorList,
    ) -> CheckedExpr? {
        // Only an integer type takes an integer literal, which fits where its value is among the type's values.
        guard case .scalar(let scalar) = type, let values = scalar.literalRange else {
            preconditionFailure("an integer literal settles only to an integer type")
        }
        let literalValue = value(magnitude, isNegative: copy isNegative, in: scalar)

        // Report a literal the type can't hold.
        if literalValue == nil {
            errors.reportKeepingMeaning(.literalDoesntFit(type: typeName), at: copy range)
        }

        // The first value past the type's own then stands for it, so the ownership checks still pass over the body. The
        // error ends the compile before that value is emitted.
        let past = isNegative ? values.lowerBound - 1 : values.upperBound + 1
        return CheckedExpr(kind: .integerLiteral(literalValue ?? past, scalar), type: type, range: range)
    }

    /// Settles the literal that `digits` write, negated where `isNegative`, which the source gives at `range`, to
    /// `type`, reporting it where `type` would round its value to infinity.
    private static func float(
        _ digits: borrowing String,
        isNegative: consuming Bool,
        as type: consuming RayoType,
        named typeName: consuming TypeName,
        at range: consuming SourceLocation,
        reporting errors: borrowing ErrorList,
    ) -> CheckedExpr? {
        // Only a floating-point type takes the literal.
        guard case .scalar(let scalar) = type, scalar.isFloatingPoint else {
            preconditionFailure("a float literal settles only to a floating-point type")
        }

        // The error leaves the body its meaning. The infinity that stands for the value is never emitted, since the
        // error ends the compile before emitting.
        let value = rounded(digits, isNegative: isNegative, to: scalar)
        if value == nil {
            errors.reportKeepingMeaning(.literalDoesntFit(type: typeName), at: copy range)
        }
        return CheckedExpr(kind: .floatLiteral(value ?? .infinity, scalar), type: type, range: range)
    }

    /// Settles `-operand`, which the source gives at `range`, to `type`, reporting it where `type` has no sign.
    private static func negation(
        _ operand: borrowing UntypedValue,
        as type: consuming RayoType,
        named typeName: consuming TypeName,
        at range: consuming SourceLocation,
        reporting errors: borrowing ErrorList,
    ) -> CheckedExpr? {
        // Negating an unsigned value overflows for every value but 0, so only a signed type has `-`. The operand
        // isn't settled then, since a negation inside it would report the same mistake again.
        guard type.isSigned else {
            errors.report(.signedOperand(op: UnaryOperator.negate.rawValue, found: typeName), at: range)
            return nil
        }

        // An operand that failed was reported.
        guard let operand = operand.settled(to: type, named: typeName, reporting: errors) else {
            return nil
        }
        return CheckedExpr(kind: .unary(.negate, operand), type: type, range: range)
    }

    /// Settles `left op right`, which the source gives at `range`, to `type`, settling both operands to it.
    private static func arithmetic(
        _ op: consuming ArithmeticOperator,
        _ left: borrowing UntypedValue,
        _ right: borrowing UntypedValue,
        as type: consuming RayoType,
        named typeName: borrowing TypeName,
        at range: consuming SourceLocation,
        reporting errors: borrowing ErrorList,
    ) -> CheckedExpr? {
        // Both operands settle, so each one's errors are reported.
        let left = left.settled(to: type, named: typeName, reporting: errors)
        let right = right.settled(to: type, named: typeName, reporting: errors)

        // The operator gives a value of their type. An operand that failed was reported.
        guard let left, let right else {
            return nil
        }

        // The type is a number type, so an operator that doesn't take it takes integers alone.
        guard op.operands.includes(type) else {
            errors.report(.integerOperands(op: op.spelling, left: copy typeName, right: copy typeName), at: range)
            return nil
        }
        return CheckedExpr(kind: .binary(.arithmetic(op), left, right), type: type, range: range)
    }
}

extension UntypedValue: TypeWaitingValue {
    /// None: the value has no type until its position gives one.
    var type: RayoType? { nil }

    var defaultType: RayoType? { .scalar(settledDefault) }

    /// Whether `type` is a number type that takes the value as written, with no arithmetic worked out.
    func fits(_ type: RayoType, in declarations: Declarations) -> Bool {
        guard canSettle(to: type, in: declarations), case .scalar(let scalar) = type else {
            return false
        }
        return switch self {
        // A literal fits where the type holds its value.
        case .integer,
            .float:
            literalsFit(in: scalar)
        // Any other value fits a type that has its operators, whatever its literals hold.
        case .negation,
            .arithmetic:
            operatorsTake(type)
        }
    }

    /// Whether `type` is a kind of number that the value settles to: a floating-point type, or an integer type where
    /// no float literal is part of the value.
    func canSettle(to type: RayoType, in _: Declarations) -> Bool {
        type.isFloatingPoint || type.isInteger && firstFloatLiteral == nil
    }

    /// Settles the value to `type` where it can settle to it, and to its default type where it can't or `type` is nil.
    func settled(
        toward type: borrowing RayoType?,
        by expressions: borrowing ExpressionChecker,
    ) -> CheckedExpr? {
        // Find the default type, which a value settles to where no other type fits.
        let errors = expressions.module.errors
        let settledDefault = settledDefault
        let defaultType = RayoType.scalar(settledDefault)

        // A float literal is no integer, whatever its value, so a position that expects one reports the literal.
        if let expected = copy type, expected.isInteger, let literal = firstFloatLiteral {
            errors.report(.floatLiteralAsInteger(type: expressions.typeName(of: expected)), at: literal)
            return nil
        }

        // A position that expects a number type settles the value to it, and one that gives no type settles it to
        // the default. A literal that type can't hold is reported, and keeps its value, since the value has that type.
        guard let expected = copy type, !canSettle(to: expected, in: expressions.module.declarations) else {
            let settledType = copy type ?? defaultType
            return settled(to: settledType, named: expressions.typeName(of: settledType), reporting: errors)
        }

        // A position whose type takes no number settles the value to the default, and reports it as a mismatch. A
        // literal the default can't hold is reported instead, as the only error. The value then fails, and the body
        // is tainted, since no checked value stands for it.
        let defaulted = settled(to: defaultType, named: expressions.typeName(of: defaultType), reporting: errors)
        guard literalsFit(in: settledDefault) else {
            errors.bodies.taint()
            return nil
        }
        return defaulted
    }
}
