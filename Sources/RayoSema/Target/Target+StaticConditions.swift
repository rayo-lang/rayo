import RayoDiagnostics
import RayoSyntax

/// Tests `static if` conditions against the target, which compare `target.platform` with platforms, and join
/// comparisons with `!`, `&&` and `||`.
extension Target {
    /// The branch of `staticIf` that the target takes, the first whose condition holds, or nil where it takes none.
    /// Every condition of an `else static if` chain is tested, whichever branch the target takes, so one that fails
    /// fails on every target; the first that fails is thrown.
    func takenBranch<Branch>(of staticIf: StaticIf<Branch>) throws(StaticConditionError) -> Branch? {
        // Test the condition, and find the branch that would be taken where it doesn't hold.
        guard let condition = staticIf.condition else {
            throw .unparsed
        }
        let holds = try meets(condition)
        let otherwise: Branch? = switch staticIf.otherwise {
        case nil:
            nil
        case .branch(let branch):
            branch
        case .staticIf(let next):
            try takenBranch(of: next)
        }
        return holds ? staticIf.then : otherwise
    }

    /// Whether the target meets `condition`. Throws the error of its first part that the target can't be tested
    /// against.
    private func meets(_ condition: Expr) throws(StaticConditionError) -> Bool {
        switch condition.unparenthesized.kind {
        case .unary(.not, let operand): try !meets(operand)
        case .binary(.and, let left, let right): try meetsBoth(left, right) { $0 && $1 }
        case .binary(.or, let left, let right): try meetsBoth(left, right) { $0 || $1 }
        case .binary(.equal, let left, let right): try platform == comparedPlatform(left, right, in: condition)
        case .binary(.notEqual, let left, let right): try platform != comparedPlatform(left, right, in: condition)
        default: throw .untestable(.unsupportedStaticCondition, at: condition.location)
        }
    }

    /// Whether the target meets `left` and `right` as `join` combines them. Both are tested, so an error in `right` is
    /// thrown whatever `left` gives.
    private func meetsBoth(
        _ left: Expr, _ right: Expr, joinedBy join: (Bool, Bool) -> Bool,
    ) throws(StaticConditionError) -> Bool {
        let meetsLeft = try meets(left)
        let meetsRight = try meets(right)
        return join(meetsLeft, meetsRight)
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
        guard let other, case .name(.implicit, let identifier) = other.unparenthesized.kind else {
            throw .untestable(.unsupportedStaticCondition, at: comparison.location)
        }
        let name = identifier.text
        guard let platform = Platform(rawValue: name) else {
            throw .untestable(.unknownPlatform(name: name), at: other.location)
        }
        return platform
    }

    /// Whether `expr` is `target.platform`, which a condition reads the target's platform by. A condition's `target`
    /// is the prelude's, never a declaration of the module or a local that shadows it.
    private static func isTargetPlatform(_ expr: Expr) -> Bool {
        guard case .name(.explicit(let base), let identifier) = expr.unparenthesized.kind else {
            return false
        }

        return base.unparenthesized.unqualifiedName?.text == "target" && identifier.text == "platform"
    }
}
