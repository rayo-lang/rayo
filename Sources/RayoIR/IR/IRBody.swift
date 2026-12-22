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

    /// Visits reachable blocks in depth-first order. Every dominator precedes the blocks it dominates.
    public func reachableBlocksInPreorder() -> [BlockID] {
        if blocks.count == 1 {
            return [BlockID(index: 0)]
        }
        return BlockOrder(self).preorder
    }
}
