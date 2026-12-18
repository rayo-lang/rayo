extension Expr {
    /// Direct child expressions and blocks in source order. This includes every branch of an `if` or `when`.
    public var children: [SyntaxChild] {
        switch kind {
        case .intLiteral, .negativeIntLiteral, .boolLiteral, .name, .implicitMember: []
        case .member(let base, _, _), .copy(let base), .consume(let base), .reference(let base),
             .mutableReference(let base), .unary(_, let base), .unsafe(let base):
            [.expression(base)]
        case .binary(_, let left, let right): [.expression(left), .expression(right)]
        case .element(let base, let index): [.expression(base), .expression(index)]
        case .call(let callee, let arguments): [.expression(callee)] + arguments.map { .expression($0.value) }
        case .arrayLiteral(let elements): elements.map(SyntaxChild.expression)
        case .if(let ifExpr): ifExpr.children
        case .when(let match): match.children
        case .unsafeBlock(let unsafeBlock): [.block(unsafeBlock.block)]
        }
    }
}
