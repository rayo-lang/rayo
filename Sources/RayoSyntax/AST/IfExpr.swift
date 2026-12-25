/// An `if` condition, its body and an optional `else` branch.
public struct IfExpr: Sendable {
    public var condition: Expr
    public var then: Block
    /// An `else if` is an `else` block containing a single `if` statement.
    public var otherwise: Block?
    /// The nesting depth of the entire `if`, including its condition and branches.
    let levels: Int

    /// The condition followed by the `then` and optional `else` blocks.
    public var children: [SyntaxChild] {
        if let otherwise {
            [.expression(condition), .block(then), .block(otherwise)]
        } else {
            [.expression(condition), .block(then)]
        }
    }
}
