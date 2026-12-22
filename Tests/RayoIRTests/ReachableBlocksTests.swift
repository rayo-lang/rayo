import RayoIR
import Testing

struct ReachableBlocksTests {
    @Test func `the reachable blocks come in depth-first order, each once, without those no path reaches`() {
        // bb0 branches to bb3 and bb1. The path through bb3 goes on to bb4, which loops back to bb3 or leaves through
        // bb1, so the walk reaches bb1 from there. Nothing leads to bb2.
        let body = body(of: [
            branch(to: 3, or: 1),
            .return(nil),
            .goto(BlockID(index: 1)),
            .goto(BlockID(index: 4)),
            branch(to: 3, or: 1),
        ])
        #expect(body.reachableBlocksInPreorder().map(\.index) == [0, 3, 4, 1])
    }

    @Test func `the first of a branch's blocks comes with all it leads to before the second`() {
        let body = body(of: [
            branch(to: 1, or: 2),
            .goto(BlockID(index: 3)),
            .goto(BlockID(index: 3)),
            .return(nil),
        ])
        #expect(body.reachableBlocksInPreorder().map(\.index) == [0, 1, 3, 2])
    }

    @Test func `a body of one block reaches that block`() {
        #expect(body(of: [.return(nil)]).reachableBlocksInPreorder().map(\.index) == [0])
    }
}

/// A body whose blocks end in `terminators`, in order, and run nothing before them.
private func body(of terminators: [Terminator]) -> IRBody {
    IRBody(locals: [], blocks: terminators.map { BasicBlock(statements: [], terminator: $0) })
}

/// A branch on a constant to the block at `then`, or to the one at `otherwise`.
private func branch(to then: Int, or otherwise: Int) -> Terminator {
    .branch(.constant(.bool(true)), then: BlockID(index: then), otherwise: BlockID(index: otherwise))
}
