/// Outgoing edges in terminator order. A switch shares its target table and visits the fallback last.
public struct Successors: RandomAccessCollection, Sendable {
    /// Ordinary branches fit inline. A switch keeps its fallback in the first slot.
    private let blocks: [2 of BlockID]
    private let targets: [SwitchTarget]
    public let endIndex: Int

    /// No successors, for a terminator that leaves the function or that no path reaches.
    init() {
        targets = []
        blocks = [2 of BlockID](repeating: BlockID(index: 0))
        endIndex = 0
    }

    /// The one successor `target`.
    init(_ target: consuming BlockID) {
        targets = []
        blocks = [2 of BlockID](repeating: target)
        endIndex = 1
    }

    /// The two successors `first` and `second`, in that order.
    init(_ first: consuming BlockID, _ second: consuming BlockID) {
        targets = []
        blocks = [first, second]
        endIndex = 2
    }

    init(_ targets: consuming [SwitchTarget], otherwise fallback: consuming BlockID) {
        endIndex = targets.count + 1
        self.targets = consume targets
        blocks = [2 of BlockID](repeating: fallback)
    }

    public var startIndex: Int { 0 }

    public subscript(position: Int) -> BlockID {
        precondition(indices.contains(position), "index out of range")
        if position < targets.count {
            return targets[position].block
        }
        return blocks[position - targets.count]
    }
}
