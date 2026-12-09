import RayoIR
import RayoLoweringTestSupport
import Testing

@Suite("Verifying where each access ends")
struct AccessScopeTests {
    @Test func `lowering's IR, whose ends the ownership stage writes later, ends no access`() throws {
        let program = try lowered("func show(_ n: &Int) {}\nfunc main() {\n    let x = 1\n    show(x)\n}")
        #expect(IRVerifier.verify(program, from: .lowering) == nil)
    }
}
