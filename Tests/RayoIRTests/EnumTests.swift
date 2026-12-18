import RayoIR
import RayoLoweringTestSupport
import Testing

struct EnumTests {
    @Test(arguments: [("idle, chase(target: Int)", 1), ("chase(target: Int), idle", 0)])
    func `the printed tag follows the case position even if no code constructs the other case`(
        cases: consuming String, tag: consuming Int
    ) throws {
        let program = try lowered("enum State { case \(cases) }\nfunc main() { _ = State.chase(target: 1) }")
        let text = IRPrinter.text(of: program)
        #expect(text.contains("enum State"))
        #expect(text.contains("case \(tag) chase(target: Int)"))
    }
}
