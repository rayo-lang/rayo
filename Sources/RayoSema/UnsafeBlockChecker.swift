import RayoCheckedProgram
import RayoSource
import RayoSyntax

/// Checks an `unsafe` block used for its value: its statements, and the expression it ends in, whose value stands in
/// the block's position and so settles as the block does.
struct UnsafeBlockChecker {
    let expressions: ExpressionChecker

    private var bodyChecker: BodyChecker { BodyChecker(expressions: expressions) }

    /// Checks `block`, which the source gives at `range`, on its own, leaving the value it ends in to wait for the
    /// block's position.
    func value(of block: Block, in range: SourceRange) -> CheckedValue? {
        // A block that ends in no expression has no value to give, which is reported after the errors in it. One that
        // ends in a statement that failed to parse may have ended in an expression, so only the syntax error stands.
        guard let last = block.lastExpression else {
            _ = bodyChecker.check(block)
            if case .error? = block.statements.last?.kind { return nil }
            expressions.file.errors.report(.valuelessUnsafeBlock, at: range)
            return nil
        }

        // The block's statements and its value share a scope of their own.
        expressions.names.enterBlock()
        defer { expressions.names.leaveBlock() }
        let statements = bodyChecker.check(block.statements.dropLast())
        return expressions.value(of: last).map { .waiting(BlockValue(statements: statements, value: $0, range: range)) }
    }
}
