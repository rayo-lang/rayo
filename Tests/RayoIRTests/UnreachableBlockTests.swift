import RayoIR
import RayoLoweringTestSupport
import Testing

/// IR in which a path from the entry reaches a block that ends in `unreachable`, and the block the verifier names.
/// Lowering ends in `unreachable` only a block that no path reaches, so the test ends a reached one so in the IR its
/// source lowers to.
struct ReachedUnreachable: CustomTestStringConvertible, Sendable {
    let testDescription: String
    /// What `main` runs, which may call `nothing`, a function that takes and returns nothing.
    let main: String
    /// The block whose terminator the test makes `unreachable`, which a path reaches.
    let block: Int
}

@Suite("Verifying that no path reaches an 'unreachable'")
struct UnreachableBlockTests {
    @Test(arguments: reachedUnreachables, [IRStage.lowering, .ownership])
    func `a block that a path reaches and that ends in 'unreachable' is a violation that names the block`(
        reached: ReachedUnreachable, stage: IRStage,
    ) throws {
        var program = try lowered("func nothing() {}\nfunc main() {\n\(reached.main)\n}")
        try program.changeBody(of: "main.main()") { $0.blocks[reached.block].terminator = .unreachable }
        let message = "the IR reaches bb\(reached.block), which ends in unreachable"
        #expect(IRVerifier.verify(program, from: stage) == IRViolation(function: "main.main()", message: message))
    }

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

private let reachedUnreachables = [
    ReachedUnreachable(testDescription: "the entry", main: "", block: 0),
    ReachedUnreachable(
        testDescription: "a branch's other block, though the branch tests a constant",
        main: "if true { nothing() } else { nothing() }",
        block: 2,
    ),
    ReachedUnreachable(
        testDescription: "a block that a loop's exit goes to",
        main: "var i = 0\nwhile i < 3 { i += 1 }",
        block: 3,
    ),
]
