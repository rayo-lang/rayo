/// `static if condition { … } else { … }`: code that the compiler keeps or drops by whether the target it compiles
/// for meets the condition. The `else` part is optional, and an `else static if` is an `else` branch whose one item is
/// the nested `static if`. A branch is a file's items at the top level, and a block in a function's body.
public struct StaticIf<Branch: Sendable>: Sendable {
    /// The condition, or nil where it failed to parse, which was reported.
    public var condition: Expr?
    public var then: Branch
    public var otherwise: Branch?
}
