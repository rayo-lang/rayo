public import RayoSource

/// A sequence of statements and the location of the closing brace.
public struct Block: Sendable {
    public var statements: [Stmt]
    public var closingBrace: SourceLocation
    /// The nesting depth of the code inside the block.
    public let levels: Int

    /// The expression in a block that contains exactly one expression statement.
    public var singleExpression: Expr? {
        guard statements.count == 1, case .expression(let expr) = statements[0].kind else {
            return nil
        }
        return expr
    }

    /// The final expression that can supply the block's value.
    public var lastExpression: Expr? {
        guard case .expression(let expr)? = statements.last?.kind else {
            return nil
        }
        return expr
    }
}

/// A block that permits unsafe operations. Its final expression can supply the block's value.
public struct UnsafeBlock: Sendable {
    public var block: Block
    /// The nesting depth of the block and its contents.
    let levels: Int
}
