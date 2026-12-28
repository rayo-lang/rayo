import RayoCheckedModule
import RayoSource
import RayoSyntax

/// Checks an `unsafe` block used for its value: its statements, and the expression it ends in, whose value settles
/// where the block stands.
struct UnsafeBlockChecker {
    /// Checks the expressions of the code that holds the block.
    let expressions: ExpressionChecker

    /// Checks `block`, which the source gives at `range`, on its own, leaving the value it ends in to wait for the
    /// block's position. `check` checks the expression it ends in, with the checker of the block's code.
    func value(
        of block: Block, in range: SourceLocation, checkingLast check: (ExpressionChecker, Expr) -> CheckedValue?,
    ) -> CheckedValue? {
        // The block's code lies inside `unsafe`.
        let expressions = expressions.insideUnsafe(at: range)
        let bodyChecker = BodyChecker(expressions: expressions)

        // A block that ends in no expression has no value to give, which is reported after the errors in it. One that
        // ends in a statement that failed to parse may have ended in an expression, so only the syntax error stands.
        guard let last = block.lastExpression else {
            _ = bodyChecker.check(block)
            if case .error? = block.statements.last?.kind { return nil }
            expressions.errors.report(.valuelessUnsafeBlock, at: range)
            return nil
        }

        // The block's statements and its value share a scope of their own.
        expressions.names.enterBlock()
        defer { expressions.names.leaveBlock() }
        let statements = bodyChecker.check(block.statements.dropLast())
        return check(expressions, last).map {
            .waiting(.block(BlockValue(statements: statements, value: $0, range: range)))
        }
    }
}
