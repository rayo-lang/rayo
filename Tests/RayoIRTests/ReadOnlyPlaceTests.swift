import RayoIR
import RayoLoweringTestSupport
import Testing

/// A source whose `f` changes a place code may change.
struct AllowedChange: CustomTestStringConvertible, Sendable {
    let testDescription: String
    /// What `f` runs after it reads `borrowed` and `owned`, which changes the place.
    let change: String
}

@Suite("Verifying that nothing changes a place code may only read")
struct ReadOnlyPlaceTests {
    @Test(arguments: allowedChanges)
    func `a change of a place code may change is no violation`(change: AllowedChange) throws {
        let program = try lowered("""
            struct Point(var x: Int, var y: Int)
            func bump(_ p: mutable &Point) {}
            func bumpInt(_ n: mutable &Int) {}
            func f(_ borrowed: &Point, _ owned: Point, _ changed: mutable &Point) {
                _ = borrowed.x + owned.x + owned.y
            \(change.change)
            }
            func main() {
                let a = Point(x: 1, y: 2)
                var c = Point(x: 1, y: 2)
                f(a, Point(x: 1, y: 2), mutable c)
                _ = c.x
            }
            """)
        #expect(IRVerifier.verify(program, from: .lowering) == nil)
        #expect(IRVerifier.verifyEmitterRules(program) == nil)
    }
}

private let allowedChanges = [
    AllowedChange(
        testDescription: "a store that gives a 'let' its value",
        change: "let fixed = Point(x: 1, y: 2)\n_ = fixed.x + fixed.y",
    ),
    AllowedChange(
        testDescription: "a store that gives a 'ref let' its value",
        change: "ref let view = &borrowed\n_ = view.y",
    ),
    AllowedChange(
        testDescription: "a store to a 'var'",
        change: "var free: Point\nfree = Point(x: 1, y: 2)\n_ = free.x + free.y",
    ),
    AllowedChange(
        testDescription: "a store to part of a 'var'",
        change: "var free = Point(x: 1, y: 2)\nfree.x = 3\n_ = free.x + free.y",
    ),
    AllowedChange(
        testDescription: "a modify access to a 'var'",
        change: "var free = Point(x: 1, y: 2)\nbump(mutable free)\n_ = free.x + free.y",
    ),
    AllowedChange(
        testDescription: "a modify access to part of a 'var'",
        change: "var free = Point(x: 1, y: 2)\nbumpInt(mutable free.y)\n_ = free.x + free.y",
    ),
    AllowedChange(
        testDescription: "a store to an owned parameter",
        change: "owned = Point(x: 1, y: 2)\n_ = owned.x + owned.y",
    ),
    AllowedChange(testDescription: "a store to part of an owned parameter", change: "owned.x = 1\n_ = owned.x"),
    AllowedChange(
        testDescription: "a modify access to an owned parameter",
        change: "bump(mutable owned)\n_ = owned.x + owned.y",
    ),
    AllowedChange(
        testDescription: "a modify access to part of an owned parameter",
        change: "bumpInt(mutable owned.y)\n_ = owned.y",
    ),
    AllowedChange(testDescription: "a store to a mutable parameter", change: "changed = Point(x: 1, y: 2)"),
    AllowedChange(testDescription: "a store to part of a mutable parameter", change: "changed.x = 1"),
    AllowedChange(testDescription: "a modify access to a mutable parameter", change: "bump(mutable changed)"),
    AllowedChange(
        testDescription: "a modify access to part of a mutable parameter",
        change: "bumpInt(mutable changed.y)",
    ),
    AllowedChange(testDescription: "a store to a temporary", change: "_ = Point(x: 3, y: 4).x"),
]
