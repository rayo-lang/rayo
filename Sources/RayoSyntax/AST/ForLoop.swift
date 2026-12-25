/// A `for` loop, which runs its body once for each value of its subject.
public struct ForLoop: Sendable {
    /// The name that stands for each value in turn, or `_` for none.
    public let name: Identifier
    /// What the loop goes over. How the source marks it says what the loop does with the values.
    public let subject: Expr
    /// The `where` condition. The body runs only for the values it holds for.
    public let condition: Expr?
    public let body: Block

    /// The loop's immediate expressions and body, in source order.
    var children: [SyntaxChild] {
        [.expression(subject)] + (condition.map { [.expression($0)] } ?? []) + [.block(body)]
    }
}
