import RayoCheckedModule
import RayoDiagnostics
import RayoSource
import RayoSyntax

/// Checks an `if` used for its value, and the branches of an `if` or a `when`: each branch's statements and the value
/// it ends in, which stands in the position of the whole and so settles as the whole does.
struct BranchChecker {
    let expressions: ExpressionChecker

    private var errors: BodyErrors { expressions.errors }
    private var bodyChecker: BodyChecker { BodyChecker(expressions: expressions) }

    /// Checks `ifExpr`, which the source gives at `range`, on its own: its condition, and each branch's statements,
    /// with the value each branch ends in left to wait for the `if`'s position.
    func value(of ifExpr: borrowing IfExpr, in range: borrowing SourceLocation) -> BranchedValue? {
        // Check the condition and the branch that every `if` has.
        let condition = expressions.check(ifExpr.condition, expecting: Expectation(.bool, at: .operand))
        let then = branch(ifExpr.then)

        // An `if` without an `else` has no value to give where its condition fails, which is reported after the
        // errors in `then`.
        guard let otherwiseBlock = ifExpr.otherwise else {
            expressions.reportSettlingErrors(of: [then?.end.value])
            errors.report(.valueIfWithoutElse, at: copy range)
            return nil
        }
        let otherwise = branch(otherwiseBlock)

        // A condition or a branch that failed was reported, and the other branch's value is settled for its own
        // errors.
        guard let condition, let then, let otherwise else {
            expressions.reportSettlingErrors(of: [then?.end.value, otherwise?.end.value])
            return nil
        }
        return BranchedValue(
            choice: .condition(condition),
            branches: [then, otherwise],
            range: copy range,
            in: expressions.module.declarations,
        )
    }

    /// Checks `block` as a branch of an `if` or a `when` used for its value, leaving the value it ends in unsettled.
    func branch(_ block: borrowing Block) -> BranchedValue.Branch? {
        // A branch that no run gets through gives no value; it is checked as a statement's branch.
        guard expressions.reachability.canComplete(copy block) else {
            return BranchedValue.Branch(statements: bodyChecker.check(copy block), end: .leaves)
        }

        // The branch's statements and its value share a scope of their own.
        expressions.names.enterBlock()
        defer {
            expressions.names.leaveBlock()
        }

        // A branch that ends in an expression gives its value.
        if let last = block.lastExpression {
            let statements = bodyChecker.check(block.statements.dropLast())
            return expressions.value(of: last).map { BranchedValue.Branch(statements: statements, end: .value($0)) }
        }

        // A branch that ends in another statement, or holds none, gives Void.
        let statements = bodyChecker.check(block.statements[...])
        let end = block.statements.last?.location ?? block.closingBrace
        return BranchedValue.Branch(statements: statements, end: .void(at: end))
    }

    /// Settles `value` toward `type`: to `type` where every branch can settle to it, and otherwise to the type the
    /// one rule for values side by side picks for its branches, reporting each branch of another type. Each branch's
    /// value stands in `position`, the whole's. Reports a value whose branches give no type.
    func settled(
        _ value: borrowing BranchedValue,
        toward type: consuming RayoType?,
        at position: borrowing Position,
    ) -> CheckedExpr? {
        // Settle to the type the position gives, where every branch can.
        if let type, value.canSettle(to: type, in: expressions.module.declarations) {
            return settled(value, expecting: Expectation(type, at: copy position))
        }

        // Settle any other value to the type its branches give, which is Void where each calls a function that returns
        // nothing.
        let declarations = expressions.module.declarations
        guard let ruled = value.ruledType ?? (value.canSettle(to: .void, in: declarations) ? .void : nil) else {
            return reportNoType(of: value)
        }

        // Report a branch of another type in the words of the expression that picks among them.
        let mismatch = switch value.choice {
        case .condition:
            ErrorCode.branchTypesDiffer
        case .match:
            ErrorCode.armTypesDiffer
        }
        return settled(value, expecting: Expectation(ruled, at: copy position, mismatch: .always(mismatch)))
    }

    /// Settles each branch of `value` to the type `expected` names, reporting each branch of another type there.
    func settled(_ value: borrowing BranchedValue, expecting expected: borrowing Expectation) -> CheckedExpr? {
        // A parameter that borrows its argument for change takes a place, which an `if` or a `when` is not: its
        // branches settle as values that are only read, and the value it gives is a temporary, which the parameter
        // refuses.
        if expected.position.borrowsForChange {
            let valueExpected = Expectation(expected.type, at: .operand, mismatch: expected.mismatch)
            return settled(value, expecting: valueExpected).flatMap { expressions.taken($0, by: expected.position) }
        }

        // Settle every branch in source order, even after one failed.
        let branches = value.branches
        let settled = branches.compactMap { settled($0, expecting: expected) }
        guard settled.count == branches.count else {
            return nil
        }

        // Pick among them as the source does.
        let kind = kind(choosing: value.choice, among: settled)
        return CheckedExpr(kind: kind, type: expected.type, range: value.range)
    }

    /// The expression that runs the one of `branches` that `choice` picks.
    private func kind(
        choosing choice: borrowing BranchedValue.Choice,
        among branches: borrowing [CheckedBranch],
    ) -> CheckedExprKind {
        switch choice {
        case .condition(let condition):
            .if(condition: condition, then: branches[0], otherwise: branches[1])
        case .match(let subject, let value, let tests):
            .match(CheckedMatch(subject: subject, value: value, arms: zip(tests, copy branches).map(CheckedArm.init)))
        }
    }

    /// Settles `branch`'s end to the type `expected` names.
    private func settled(
        _ branch: borrowing BranchedValue.Branch,
        expecting expected: borrowing Expectation,
    ) -> CheckedBranch? {
        // Keep the statements however the branch ends.
        let statements = branch.statements
        return switch branch.end {
        // A value settles to the type, or reports its mismatch.
        case .value(let value):
            expressions.settled(value, expecting: expected).map {
                CheckedBranch(statements: statements, value: expressions.leavingBlock($0))
            }
        // Void must be what the type takes, and is reported where the branch ends otherwise.
        case .void(let end):
            expressions.fits(.void, at: end, copy expected) ? CheckedBranch(statements: statements, value: nil) : nil
        // A branch that no run gets through fits any type.
        case .leaves:
            CheckedBranch(statements: statements, value: nil)
        }
    }

    /// Reports `value`, whose branches give no type, and returns nil. Where every branch leaves, the whole has no
    /// value; otherwise each branch's value is settled with no type, which reports why it has none, as `[]` does.
    private func reportNoType(of value: borrowing BranchedValue) -> CheckedExpr? {
        // Where no run gets through, there is no branch to ask.
        let values = value.ends.compactMap(\.value)
        if values.isEmpty {
            switch value.choice {
            case .condition:
                errors.report(.valueIfLeavesEveryBranch, at: value.range)
            case .match:
                errors.report(.matchLeavesEveryArm, at: value.range)
            }
        }

        // A branch that ends in a missing result may have given the others their type.
        guard !expressions.reportMissingResults(among: values) else {
            return nil
        }

        // Any other branch says why it gives no type.
        for branchValue in values {
            _ = expressions.settled(branchValue, toward: nil, at: .operand)
        }
        return nil
    }
}
