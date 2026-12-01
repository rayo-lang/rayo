/// `unsafe { … }`: a block whose code the compiler takes on trust. Used for its value, it gives the value of the
/// expression it ends in.
public struct UnsafeBlock: Sendable {
    public var block: Block
    /// How many levels deep the block nests as an expression: one more than the deepest part of its statements.
    let levels: Int
}
