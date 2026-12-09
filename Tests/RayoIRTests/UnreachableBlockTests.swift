import RayoIR
import RayoLoweringTestSupport
import Testing

@Suite("Verifying that no path reaches an 'unreachable'")
struct UnreachableBlockTests {
    @Test(arguments: [IRStage.lowering, .ownership])
    func `a block that no path reaches may end in 'unreachable'`(stage: IRStage) throws {
        // The block after the `return` ends in `unreachable`, and the loop's end, which no path reaches, goes back
        // to its header.
        let program = try lowered("""
            func one() -> Int {
                while true { return 1 }
            }
            func main() { _ = one() }
            """)
        #expect(try program.body(of: "main.one()").blocks.contains { $0.terminator == .unreachable })
        #expect(IRVerifier.verify(program, from: stage) == nil)
    }
}
