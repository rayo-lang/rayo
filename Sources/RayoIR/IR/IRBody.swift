import RayoCheckedModule

/// The body of a function of the program, as a control-flow graph.
public struct IRBody: Equatable, Sendable {
    /// The locals, indexed by `LocalID`: the body's own locals first, its function's parameters first among them,
    /// then the temporaries that lowering adds.
    public var locals: [IRLocal]
    /// Block zero is the entry. The remaining IDs identify blocks independently of execution order.
    public var blocks: [BasicBlock]

    public init(locals: consuming [IRLocal], blocks: consuming [BasicBlock]) {
        self.locals = consume locals
        self.blocks = consume blocks
    }

    /// The blocks that some path from the entry reaches, in the order a depth-first walk reaches them. Every dominator
    /// precedes the blocks it dominates.
    public func reachableBlocksInPreorder() -> [BlockID] {
        // Walk depth first from the entry, holding the blocks the walk has yet to take.
        var preorder: [BlockID] = []
        var isReached = Array(repeating: false, count: blocks.count)
        var waiting = [BlockID(index: 0)]
        while let block = waiting.popLast() {
            // Reach the block the first time the walk takes it. It may wait once for each edge into it.
            guard !isReached[block.index] else {
                continue
            }
            isReached[block.index] = true
            preorder.append(block)

            // Go on to its successors. The first is added last, so the walk takes all it leads to before the next.
            waiting += blocks[block.index].terminator.successors.reversed()
        }
        return preorder
    }
}
