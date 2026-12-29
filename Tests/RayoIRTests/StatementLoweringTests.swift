import RayoIR
import RayoLoweringTestSupport
import RayoSema
import RayoSemaTestSupport
import SnapshotTesting
import Testing

@Suite("Lowering statements")
struct StatementLoweringTests {
    @Test func `a declaration starts its local's life, then stores its value in it`() throws {
        try expectLowering(ofMain: "let x = 1", toMatch: "declaration")
    }

    @Test func `an expression statement computes its value and keeps it nowhere`() throws {
        try expectLowering(ofMain: "print(1 + 2)", toMatch: "expression-statement", seeing: standInPrelude)
    }

    @Test func `a declaration without a value only starts its local's life`() throws {
        try expectLowering(ofMain: "var x: Int\nx = 1", toMatch: "declaration-without-value")
    }

    @Test func `a declaration of several locals without values starts each one's life`() throws {
        try expectLowering(ofMain: "let a: Int, b: Int\na = 1\nb = 2", toMatch: "declarations-without-values")
    }

    @Test func `a later local of a declaration is declared after, and reads, an earlier one`() throws {
        let body = "let a = 1, b = copy a + 1, c: Int\nc = 3\nprint(a + b + c)"
        try expectLowering(ofMain: body, toMatch: "several-bindings", seeing: standInPrelude)
    }

    @Test func `a 'static if' marks each local its untaken branches read, before the statements of the taken one`()
        throws {
        // No target meets the condition, so the snapshot is the same on every host.
        let body = """
            let x = 1
            let y = 2
            static if target.platform == .macOS && target.platform == .linux {
                print(y)
                print(x)
            } else {
                print(x)
            }
            """
        try expectLowering(ofMain: body, toMatch: "other-target-reads", seeing: standInPrelude)
    }

    @Test func `a 'static if' marks the path that each exit of its untaken branches takes`() throws {
        // No target meets the condition, so the snapshot is the same on every host.
        let source = """
            struct Item(var n: Int) { deinit {} }
            func main() {
                var item = Item(n: 3)
                while true {
                    static if target.platform == .macOS && target.platform == .linux {
                        if true { break }
                        item.n = 4
                        return
                    }
                }
            }
            """
        try expectLowering(of: source, toMatch: "other-target-exits")
    }

    // Linux takes the branch, and Windows none, as the target does.
    @Test func `a 'static if' marks where the other platforms' runs part, and where each jump of theirs goes`() throws {
        let source = """
            struct Item(var n: Int) { deinit {} }
            func main() {
                var item = Item(n: 3)
                while true {
                    static if target.platform == .linux {
                        if true { break }
                        item.n = 4
                        return
                    }
                }
            }
            """
        let program = try lowered(source, for: Target(platform: .macOS, architecture: .arm64))
        Snapshot("other-target-fork.ir").expect(IRPrinter.text(of: program))
    }

    @Test func `an assignment stores its value in the local`() throws {
        try expectLowering(ofMain: "var x = 1\nx = 2", toMatch: "assignment")
    }

    @Test func `a compound assignment applies its operator to the local and the value`() throws {
        try expectLowering(ofMain: "var x = 1\nx += 3", toMatch: "compound-assignment")
    }

    @Test
    func `a compound assignment computes a value that is an operation into a temporary, then applies its operator`()
        throws {
        try expectLowering(ofMain: "var x = 1\nx += 2 * 3", toMatch: "compound-assignment-of-operation")
    }

    @Test func `each compound assignment applies its own operator`() throws {
        let body = "var x = 9\nx += 1\nx -= 2\nx *= 3\nx /= 4\nx %= 5"
        try expectLowering(ofMain: body, toMatch: "compound-assignments")
    }
}
