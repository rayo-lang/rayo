import RayoIR
import Testing

@Suite("The blocks a terminator continues in")
struct SuccessorTests {
    @Test func `a terminator that leaves the function or that no path reaches continues in no block`() {
        #expect(Array(Terminator.return(nil).successors).isEmpty)
        #expect(Array(Terminator.unreachable.successors).isEmpty)
    }

    @Test func `a goto continues in its target`() {
        #expect(Array(Terminator.goto(BlockID(index: 3)).successors) == [BlockID(index: 3)])
    }

    @Test func `a branch continues in its then block, then its otherwise block`() {
        let branch = Terminator.branch(.constant(.bool(true)), then: BlockID(index: 2), otherwise: BlockID(index: 1))
        #expect(Array(branch.successors) == [BlockID(index: 2), BlockID(index: 1)])
    }
}
