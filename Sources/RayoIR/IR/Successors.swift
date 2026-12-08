/// The blocks that a terminator can continue in, in order: none, one, or a branch's two. They are held in place, so
/// reading a terminator's successors allocates nothing.
public struct Successors: RandomAccessCollection, Sendable {
    /// The successors, with the first repeated in each slot past `endIndex`, since an inline array fills every slot.
    private let blocks: [2 of BlockID]
    public let endIndex: Int

    /// No successors, for a terminator that leaves the function or that no path reaches.
    init() {
        blocks = [2 of BlockID](repeating: BlockID(index: 0))
        endIndex = 0
    }

    /// The one successor `target`.
    init(_ target: BlockID) {
        blocks = [2 of BlockID](repeating: target)
        endIndex = 1
    }

    /// The two successors `first` and `second`, in that order.
    init(_ first: BlockID, _ second: BlockID) {
        blocks = [first, second]
        endIndex = 2
    }

    public var startIndex: Int { 0 }

    public subscript(position: Int) -> BlockID {
        precondition(position < endIndex, "index out of range")
        return blocks[position]
    }
}
