@testable import RayoLLVM
import Testing

@Suite("Running programs whose C functions keep an address")
struct KeptAddressTests {
    @Test(arguments: Lender.allCases, Build.allCases)
    func `a local whose address C keeps shares its memory with no later local`(lender: Lender, build: Build) throws {
        // `poke` changes `e` after its last use, while `g` is in use.
        let source = """
            func main() {
                var e = Big(a: 1, b: 2, c: 3)
                \(lender.rawValue)(mutable e)
                print(e.a)
                var g = Big(a: 5, b: 6, c: 7)
                unsafe rayo_test_look(ptr(to: mutable g.a))
                unsafe rayo_test_poke()
                print(g.a)
            }
            """
        #expect(try run(source + declarations, in: build) == .init(printed: "1\n5\n"))
    }

    @Test(arguments: Lender.allCases, Build.allCases)
    func `a read after C changes a place through an address it kept finds the change`(
        lender: Lender,
        build: Build,
    ) throws {
        let source = """
            func main() {
                var e = Big(a: 1, b: 2, c: 3)
                \(lender.rawValue)(mutable e)
                let before = e.a
                unsafe rayo_test_poke()
                print(before)
                print(e.a)
            }
            """
        #expect(try run(source + declarations, in: build) == .init(printed: "1\n101\n"))
    }

    // Operands and arguments are evaluated from left to right, so `a` is read before `poke` changes it, whether or
    // not the call that leads to `poke` is given a pointer.
    @Test(arguments: [
        "a + bump()", "a + bump(p)", "a + bumpThrough()", "a + bumpInTurn(2)", "first(a, bump())", "[a, bump()][0]",
        "a + (if a == 1 { bump() } else { 0 })", "a + Bumper(n: 0).bump()",
    ], Build.allCases)
    func `an operand is read before a later call has C change its place`(sum: String, build: Build) throws {
        let source = """
            func main() {
                var a = 1
                let p = unsafe ptr(to: mutable a)
                unsafe rayo_test_stash(p)
                print(\(sum))
                print(a)
            }
            func first(_ a: Int, _ b: Int) -> Int {
                _ = b
                return a
            }
            """
        #expect(try run(source + declarations, in: build) == .init(printed: "1\n101\n"))
    }

    /// The functions of `declarations` that have C keep the address of a part of the place they are lent.
    enum Lender: String, CaseIterable {
        /// Calls C itself.
        case register
        /// Calls `register`.
        case registerThrough
        /// Calls a function that calls it back, and that calls `register`.
        case registerInTurn
    }

    /// The C functions the programs call, and the functions that lead to them. Each `bump` gives 0.
    private let declarations = """

        extern(c) func rayo_test_stash(_ p: *Int)
        extern(c) func rayo_test_poke()
        extern(c) func rayo_test_look(_ p: *Int)
        struct Big(var a: Int, var b: Int, var c: Int)
        func register(_ e: mutable &Big) {
            unsafe rayo_test_stash(ptr(to: mutable e.a))
        }
        func registerThrough(_ e: mutable &Big) {
            register(mutable e)
        }
        func registerInTurn(_ e: mutable &Big) {
            takeTurn(mutable e, 2)
        }
        func takeTurn(_ e: mutable &Big, _ turns: Int) {
            if turns == 0 {
                register(mutable e)
            } else {
                passTurn(mutable e, turns - 1)
            }
        }
        func passTurn(_ e: mutable &Big, _ turns: Int) {
            takeTurn(mutable e, turns)
        }
        func bump() -> Int {
            unsafe rayo_test_poke()
            return 0
        }
        func bump(_ p: *Int) -> Int {
            _ = p
            return bump()
        }
        func bumpThrough() -> Int { bump() }
        func bumpInTurn(_ turns: Int) -> Int {
            if turns == 0 { bump() } else { passBump(turns - 1) }
        }
        func passBump(_ turns: Int) -> Int { bumpInTurn(turns) }
        struct Bumper(var n: Int) {
            func bump() -> Int {
                unsafe rayo_test_poke()
                return n
            }
        }
        """
}
