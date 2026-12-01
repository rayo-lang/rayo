import RayoCheckedProgram

/// Whether a typed value can stand where a position expects a type, and the value as it stands there. This is the
/// one place that decides it: a value fits its own type, where it stands as it is, and an integer fits each type it
/// widens to, where it stands converted to that type.
enum TypeFit {
    /// Whether a value of `type` can stand where a position expects `expected`.
    static func fits(_ type: RayoType, _ expected: RayoType) -> Bool {
        type == expected || type.widens(to: expected)
    }

    /// `value` as it stands where a position expects `expected`, or nil where it can't stand there.
    static func fitted(_ value: CheckedExpr, to expected: RayoType) -> CheckedExpr? {
        if value.type == expected { return value }

        // A widening is the conversion to the wider type, which never fails, since that type holds the value.
        guard case .scalar(let source) = value.type, case .scalar(let target) = expected,
              source.widens(to: target) else { return nil }
        let conversion = Callee.builtin(.conversion(from: source, to: target))
        return CheckedExpr(kind: .call(conversion, arguments: [.owned(value)]), type: expected, range: value.range)
    }
}
