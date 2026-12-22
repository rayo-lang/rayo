import RayoIR
@testable import RayoOwnership
import Testing

struct BodyEffectsTests {
    // The loop's header is bb1, its body bb2, and its exit bb3, which drops a constant.
    private let source = """
        func main() {
            var i = 0
            while i < 3 { i += 1 }
            _ = 1
        }
        """

    @Test func `a body's effects give each block its statements' in turn, then its terminator's`() throws {
        let body = try mainBody()
        let effects = BodyEffects(body)
        for (index, block) in body.blocks.enumerated() {
            let expected = block.statements.map(\.effects) + [block.terminator.effects]
            #expect(effects[BlockID(index: index)].map(Array.init) == expected)
            #expect(Array(effects[BlockID(index: index)].all) == expected.flatMap(\.self))
        }
    }

    @Test func `a statement or a jump that does nothing has effects of its own, which are none`() throws {
        // The entry block declares `i`, stores in it and jumps on. The exit block drops a constant, then returns.
        let effects = BodyEffects(try mainBody())
        #expect(effects[BlockID(index: 0)].map(\.count) == [1, 1, 0])
        #expect(effects[BlockID(index: 3)].map(Array.init) == [[], [.exit]])
    }

    /// The body of the source's `main`, before the ownership stage ends its accesses and locals' lives.
    private func mainBody() throws -> IRBody {
        let program = try program(of: source)
        return try #require(program.bodies[program.function(named: "main()")])
    }
}
