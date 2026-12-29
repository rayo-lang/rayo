import RayoDiagnostics
import RayoSyntax

/// Tests `static if` conditions against the target, which compare `target.platform` with platforms, and join
/// comparisons with `!`, `&&` and `||`.
extension Target {
    /// The branch of `staticIf` that the target takes, nil where it takes none, and the branches it doesn't, in source
    /// order; or nil where a condition fails, which is reported to `errors` unless the parser reported it.
    func branches<Branch>(
        of staticIf: StaticIf<Branch>,
        reporting errors: some ErrorReporter,
    ) -> (taken: Branch?, untaken: [Branch])? {
        do {
            return try branches(of: staticIf)
        } catch {
            error.report(to: errors)
            return nil
        }
    }

    /// The branch of `staticIf` that the target takes, nil where it takes none, and the branches it doesn't, in source
    /// order. Every condition of an `else static if` chain is tested, whichever branch the target takes, so one that
    /// fails fails on every target; the first that fails is thrown.
    func branches<Branch>(
        of staticIf: StaticIf<Branch>,
    ) throws(StaticConditionError) -> (taken: Branch?, untaken: [Branch]) {
        var untaken = staticIf.branches
        let taken = try takenIndex(in: staticIf).map { untaken.remove(at: $0) }
        return (taken, untaken)
    }

    /// The branch of `staticIf` that a target of each other platform takes, nil inside for one that takes none, with
    /// that target; or nil for a platform that takes the same branch as this target. A condition tests the platform
    /// alone, so a target of any architecture stands for its platform.
    func branchesOfOtherPlatforms<Branch>(
        in staticIf: StaticIf<Branch>,
    ) -> [(target: Target, branch: Branch?)?] {
        // Every condition is tested on every platform, so one that fails there failed here too, and was reported.
        let own = try? takenIndex(in: staticIf)
        let branches = staticIf.branches
        return Platform.allCases.filter { $0 != platform }.map { other in
            let target = Target(platform: other, architecture: architecture)
            let taken = try? target.takenIndex(in: staticIf)
            return taken == own ? nil : (target, taken.map { branches[$0] })
        }
    }

    /// The index among the branches of `staticIf` of the one that the target takes, the first whose condition holds,
    /// or nil where it takes none. Every condition is tested, whichever branch the target takes.
    private func takenIndex<Branch>(in staticIf: StaticIf<Branch>) throws(StaticConditionError) -> Int? {
        // Test the condition, and find the branch that would be taken where it doesn't hold.
        guard let condition = staticIf.condition else {
            throw .unparsed
        }
        let holds = try meets(condition)
        let otherwise: Int? = switch staticIf.otherwise {
        case nil:
            nil
        case .branch:
            0
        case .staticIf(let next):
            try takenIndex(in: next)
        }

        // Count this branch before those after it.
        return holds ? 0 : otherwise.map { $0 + 1 }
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
