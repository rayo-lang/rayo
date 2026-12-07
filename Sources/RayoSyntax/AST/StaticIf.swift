/// `static if condition { … } else { … }`: code that the compiler keeps or drops by whether the target it compiles
/// for meets the condition. The `else` part is optional, and may be an `else static if`. A branch is a file's items at
/// the top level, and a block in a function's body.
public struct StaticIf<Branch: Sendable>: Sendable {
    /// The condition, or nil where it failed to parse, which was reported.
    public var condition: Expr?
    public var then: Branch
    public var otherwise: StaticElse<Branch>?

    /// The branches of this `static if` and of each `else static if` after it, in source order.
    public var branches: [Branch] {
        switch otherwise {
        case nil: [then]
        case .branch(let branch): [then, branch]
        case .staticIf(let next): [then] + next.branches
        }
    }
}

/// What follows a `static if`'s `else`: a branch, or the next `static if` of an `else static if` chain.
public indirect enum StaticElse<Branch: Sendable>: Sendable {
    case branch(Branch)
    case staticIf(StaticIf<Branch>)
}
