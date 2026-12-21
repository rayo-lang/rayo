/// A compile-time conditional. Each branch contains top-level items at file scope or a block inside a function.
public struct StaticIf<Branch: Sendable>: Sendable {
    /// The condition is `nil` if the parser couldn't read it.
    public var condition: Expr?
    public var then: Branch
    public var otherwise: StaticElse<Branch>?

    /// All branches in source order, including those in the `else static if` chain.
    public var branches: [Branch] {
        switch otherwise {
        case nil:
            [then]
        case .branch(let branch):
            [then, branch]
        case .staticIf(let next):
            [then] + next.branches
        }
    }
}

/// An `else` branch or another compile-time condition.
public indirect enum StaticElse<Branch: Sendable>: Sendable {
    case branch(Branch)
    case staticIf(StaticIf<Branch>)
}

extension StaticIf<Block> {
    /// The conditions and blocks of the entire `static if` chain in source order.
    public var children: [SyntaxChild] {
        // Append each branch to the same array as we follow the chain.
        var result: [SyntaxChild] = []
        var current = self
        while true {
            if let condition = current.condition {
                result.append(.expression(condition))
            }
            result.append(.block(current.then))

            switch current.otherwise {
            case nil:
                return consume result
            case .branch(let block):
                result.append(.block(block))
                return consume result
            case .staticIf(let next):
                current = next
            }
        }
    }
}
