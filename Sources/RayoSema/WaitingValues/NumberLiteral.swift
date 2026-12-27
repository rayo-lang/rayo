import RayoCheckedModule
import RayoDiagnostics
import RayoSource
import RayoSyntax

/// A number literal, which has no type of its own until one settles it.
enum NumberLiteral {
    /// An integer's magnitude and sign before the checker chooses its type.
    case integer(magnitude: IntegerMagnitude, isNegative: Bool, range: SourceLocation)
    /// A float literal's digits, as the source writes them, and its sign. They round once, to the type that the literal
    /// settles to.
    case float(digits: String, isNegative: Bool, range: SourceLocation)

    /// Applies the sign before checking the type's limits so values such as `-128` fit in `Int8`.
    func negated(at range: consuming SourceLocation) -> NumberLiteral {
        switch self {
        case .integer(let magnitude, let isNegative, _):
            .integer(magnitude: magnitude, isNegative: !isNegative, range: range)
        case .float(let digits, let isNegative, _):
            .float(digits: digits, isNegative: !isNegative, range: range)
        }
    }

    /// The type the literal settles to where nothing else gives it one.
    private var settledDefault: ScalarType {
        switch self {
        case .integer:
            .int
        case .float:
            .double
        }
    }

    /// Whether `type` holds the literal's value.
    private func holdsValue(in type: borrowing ScalarType) -> Bool {
        switch self {
        case .integer(let magnitude, _, _) where type.isFloatingPoint:
            Self.rounded(magnitude.description, isNegative: false, to: type) != nil
        case .integer(let magnitude, let isNegative, _):
            Self.value(magnitude, isNegative: isNegative, in: type) != nil
        case .float(let digits, _, _):
            Self.rounded(digits, isNegative: false, to: type) != nil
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
        let magnitude = LiteralDigits(copy digits).rounded(to: type)
        guard magnitude.isFinite else {
            return nil
        }
        return isNegative ? -magnitude : magnitude
    }

    /// Settles the literal to `type`, a number type that takes it, reporting one whose value `type` can't hold. An
    /// error names `type` as `typeName`.
    func settled(to type: RayoType, named typeName: TypeName, reporting errors: BodyErrors) -> CheckedExpr? {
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
        reporting errors: borrowing BodyErrors,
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
        reporting errors: borrowing BodyErrors,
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
}

extension NumberLiteral: TypeWaitingForm {
    /// None: the literal has no type until its position gives one.
    var type: RayoType? { nil }

    var defaultType: RayoType? { .scalar(settledDefault) }

    /// Whether `type` is a number type that takes the literal and holds its value.
    func fits(_ type: borrowing RayoType, in declarations: borrowing Declarations) -> Bool {
        guard canSettle(to: type), case .scalar(let scalar) = copy type else {
            return false
        }
        return holdsValue(in: scalar)
    }

    /// Whether `type` is a kind of number that the literal settles to: a floating-point type, or, for an integer
    /// literal, an integer type.
    func canSettle(to type: borrowing RayoType) -> Bool {
        type.isFloatingPoint || type.isInteger && !settledDefault.isFloatingPoint
    }

    /// Settles the literal to `type` where it can settle to it, and to its default type where it can't or `type` is
    /// nil.
    func settled(
        toward type: borrowing RayoType?,
        by expressions: borrowing ExpressionChecker,
    ) -> CheckedExpr? {
        // A float literal is no integer, whatever its value, so a position that expects one reports the literal.
        let errors = expressions.errors
        if let expected = copy type, expected.isInteger, case .float(_, _, let range) = self {
            errors.report(.floatLiteralAsInteger(type: expressions.typeName(of: expected)), at: range)
            return nil
        }

        // A position that expects a number type settles the literal to it, and one that gives no type settles it to
        // the default. A literal that type can't hold is reported, and keeps its value, since the value has that type.
        let defaultType = RayoType.scalar(settledDefault)
        guard let expected = copy type, !canSettle(to: expected) else {
            let settledType = copy type ?? defaultType
            return settled(to: settledType, named: expressions.typeName(of: settledType), reporting: errors)
        }

        // A position whose type takes no number settles the literal to the default, and reports it as a mismatch. One
        // the default can't hold is reported instead, as the only error. The value then fails, and the body is
        // tainted, since no checked value stands for it.
        let defaulted = settled(to: defaultType, named: expressions.typeName(of: defaultType), reporting: errors)
        guard holdsValue(in: settledDefault) else {
            errors.taint()
            return nil
        }
        return defaulted
    }

    /// Reports a literal that its default type can't hold.
    func reportErrors(by expressions: borrowing ExpressionChecker) {
        _ = settled(toward: nil, by: expressions)
    }
}
