import RayoCheckedModule

/// Whether a typed value or a place can stand where a position expects a type, and the value as it stands there. A
/// value fits its own type and each type it widens to, but a place fits only its own type, since it stands there
/// itself.
enum TypeFit {
    /// Whether a value of `type` can stand where a position expects `expected`.
    static func fits(_ type: borrowing RayoType, _ expected: borrowing RayoType) -> Bool {
        copy type == copy expected || type.widens(to: copy expected)
    }

    /// Whether a place of `type`, which a position refers to or is lent, can stand where it expects `expected`.
    static func placeFits(_ type: borrowing RayoType, _ expected: borrowing RayoType) -> Bool {
        copy type == copy expected
    }

    /// `value` as it stands where a position expects `expected`, or nil where it can't stand there.
    static func fitted(_ value: borrowing CheckedExpr, to expected: borrowing RayoType) -> CheckedExpr? {
        // A value of the type itself stands there as it is.
        if value.type == copy expected {
            return copy value
        }

        // Any other value stands there only where its type widens to the expected one.
        guard case .scalar(let source) = value.type, case .scalar(let target) = copy expected,
              source.widens(to: target) else {
            return nil
        }

        // Convert it to the wider type, which never fails, since that type holds the value.
        let conversion = Callee.builtin(.conversion(from: source, to: target))
        let call = CheckedExprKind.call(conversion, arguments: [.owned(copy value)], pointers: .none)
        return CheckedExpr(kind: call, type: copy expected, range: value.range)
    }
}
