import RayoDiagnostics
import RayoSyntax

/// Tests `static if` conditions against the target, which compare `target.platform` with platforms, and join
/// comparisons with `!`, `&&` and `||`.
extension Target {
    /// Whether the target meets `condition`, or nil where it fails: where it failed to parse, which was reported, or
    /// is no condition the target can be tested against, which is reported here.
    func meets(_ condition: Expr?, reporting errors: ErrorList) -> Bool? {
        guard let condition else { return nil }
        do {
            return try meets(condition)
        } catch {
            errors.report(error.code, at: error.range)
            return nil
        }
    }

    /// Whether the target meets `condition`. Throws the error of its first part that the target can't be tested
    /// against.
    func meets(_ condition: Expr) throws(StaticConditionError) -> Bool {
        switch condition.kind {
        case .unary(.not, let operand):
            return try !meets(operand)

        // Both operands are tested, so an error in the right one is reported whatever the left one gives.
        case .binary(.and, let left, let right):
            let (meetsLeft, meetsRight) = (try meets(left), try meets(right))
            return meetsLeft && meetsRight
        case .binary(.or, let left, let right):
            let (meetsLeft, meetsRight) = (try meets(left), try meets(right))
            return meetsLeft || meetsRight

        case .binary(.equal, let left, let right):
            return try platform == comparedPlatform(left, right, in: condition)
        case .binary(.notEqual, let left, let right):
            return try platform != comparedPlatform(left, right, in: condition)

        default:
            throw StaticConditionError(code: .unsupportedStaticCondition, range: condition.range)
        }
    }

    /// The platform that `comparison`, whose operands are `left` and `right`, compares `target.platform` with, which
    /// stands on either side.
    private func comparedPlatform(
        _ left: Expr, _ right: Expr, in comparison: Expr,
    ) throws(StaticConditionError) -> Platform {
        // The operand across from `target.platform` names the platform, as an implicit member such as `.linux`.
        let other: Expr? = switch (Self.isTargetPlatform(left), Self.isTargetPlatform(right)) {
        case (true, _): right
        case (_, true): left
        default: nil
        }
        guard let other, case .implicitMember(let name) = other.kind else {
            throw StaticConditionError(code: .unsupportedStaticCondition, range: comparison.range)
        }
        guard let platform = Platform(rawValue: name) else {
            throw StaticConditionError(code: .unknownPlatform(name: name), range: other.range)
        }
        return platform
    }

    /// Whether `expr` is `target.platform`, which a condition reads the target's platform by.
    private static func isTargetPlatform(_ expr: Expr) -> Bool {
        guard case .member(let base, name: "platform", _) = expr.kind, case .name("target") = base.kind else {
            return false
        }
        return true
    }
}
