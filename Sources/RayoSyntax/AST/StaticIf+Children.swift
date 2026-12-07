extension StaticIf<Block> {
    /// The condition where it parsed, then the block kept where it holds, then what follows the `else`: its block, or
    /// the children of the next `static if`.
    public var children: [SyntaxChild] {
        let condition = condition.map { [SyntaxChild.expression($0)] } ?? []
        let otherwise: [SyntaxChild] = switch otherwise {
        case nil: []
        case .branch(let block): [.block(block)]
        case .staticIf(let next): next.children
        }
        return condition + [.block(then)] + otherwise
    }
}
