import RayoIR
import Testing

@Suite("The blocks a terminator continues in")
struct SuccessorTests {
    @Test func `redirecting one shared edge leaves all other edges intact`() {
        // Send both cases and the fallback to the same block.
        let shared = BlockID(index: 1)
        let replacement = BlockID(index: 2)
        let dispatch = Terminator.switchInt(
            .constant(.integer(0, .int)),
            cases: [SwitchTarget(value: 1, block: shared), SwitchTarget(value: 2, block: shared)],
            otherwise: shared
        )

        // Redirect each edge independently and preserve the selector.
        for edge in dispatch.successors.indices {
            var expected = [shared, shared, shared]
            expected[edge] = replacement
            let redirected = dispatch.replacingSuccessor(at: edge, with: replacement)
            #expect(Array(redirected.successors) == expected)
            #expect(redirected.operand == dispatch.operand)
        }
    }

    @Test func `an integer switch keeps each outgoing edge including shared targets and the fallback`() {
        let selector = Operand.constant(.integer(-1, .int))
        let shared = BlockID(index: 4)
        let other = BlockID(index: 1)
        let fallback = BlockID(index: 2)
        let dispatch = Terminator.switchInt(selector, cases: [
            SwitchTarget(value: -1, block: shared),
            SwitchTarget(value: 0, block: other),
            SwitchTarget(value: 7, block: shared),
        ], otherwise: fallback)
        #expect(dispatch.operand == selector)
        #expect(Array(dispatch.successors) == [shared, other, shared, fallback])
    }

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
