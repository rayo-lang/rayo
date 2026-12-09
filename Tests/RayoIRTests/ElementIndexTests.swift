import RayoIR
import RayoLoweringTestSupport
import Testing

@Suite("Verifying that each index a local holds is checked against its array's count")
struct ElementIndexTests {
    @Test func `a temporary index stored only by a check below its array's count is no violation`() throws {
        let program = try lowered("""
            func main() {
                let a: [2 of Int] = .init(repeating: 0)
                let i: UInt = 1
                _ = a[i]
            }
            """)
        #expect(IRVerifier.verify(program, from: .lowering) == nil)
    }
}
