import RayoCheckedProgram

/// Whether a typed value or a place can stand where a position expects a type, and the value as it stands there. A
/// value fits its own type and each type it widens to, but a place fits only its own type, since it stands there
/// itself.
enum TypeFit {
    /// Whether a value of `type` can stand where a position expects `expected`.
    static func fits(_ type: RayoType, _ expected: RayoType) -> Bool {
        type == expected || type.widens(to: expected)
    }

    /// Whether a place of `type`, which a position refers to or is lent, can stand where it expects `expected`.
    static func placeFits(_ type: RayoType, _ expected: RayoType) -> Bool {
        type == expected
    }

    /// `value` as it stands where a position expects `expected`, or nil where it can't stand there.
    static func fitted(_ value: CheckedExpr, to expected: RayoType) -> CheckedExpr? {
        if value.type == expected { return value }

        // A widening is the conversion to the wider type, which never fails, since that type holds the value.
        guard case .scalar(let source) = value.type, case .scalar(let target) = expected,
              source.widens(to: target) else { return nil }
        let conversion = Callee.builtin(.conversion(from: source, to: target))
        let call = CheckedExprKind.call(conversion, arguments: [.owned(value)], mayChangePointees: false)
        return CheckedExpr(kind: call, type: expected, range: value.range)
    }
}
