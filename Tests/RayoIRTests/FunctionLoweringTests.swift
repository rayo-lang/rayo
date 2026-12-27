import RayoCheckedModule
import RayoIR
import RayoLoweringTestSupport
import RayoSemaTestSupport
import Testing

@Suite("Lowering functions")
struct FunctionLoweringTests {
    @Test func `a call names the function it calls, and passes a constant argument as it is`() throws {
        let source = "func main() {\nlet x = double(3)\n}\nfunc double(_ n: Int) -> Int { n * 2 }"
        try expectLowering(of: source, toMatch: "call")
    }

    @Test func `a borrowed argument is a read access, begun as the call begins, which lowering never ends`() throws {
        // The computed argument is computed before either access begins, and the accesses begin in their order.
        let source = """
            func main() {
                let x = 1
                let y = 2
                add(&x, x + 1, &y)
            }
            func add(_ a: &Int, _ b: Int, _ c: &Int) {}
            """
        try expectLowering(of: source, toMatch: "borrowed-arguments")
    }

    @Test func `a mutable argument is a modify access to the place it names, begun as the call begins`() throws {
        let source = """
            func main() {
                var x = 1
                bump(mutable x)
                print(x)
            }
            func bump(_ n: mutable &Int) {}
            """
        try expectLowering(of: source, toMatch: "mutable-argument", seeing: standInPrelude)
    }

    @Test func `a copied argument is made in a temporary where the source writes it, and the call takes that`()
        throws {
        // The copied local is read once, for the copy, and the call borrows only the local it lends.
        let source = """
            func main() {
                let x = 1
                add(copy x, &x)
            }
            func add(_ a: Int, _ b: &Int) {}
            """
        try expectLowering(of: source, toMatch: "copied-argument")
    }

    @Test func `a copy is made before a later operand or argument changes the place it copies`() throws {
        // Each `if` assigns the copied place, after the copy, so the copy holds the value from before; the value
        // assigned to `x` is never read.
        let source = """
            func main() {
                var x = 1
                let y = (copy x) + if true { x = 10; 1 } else { 2 }
                print(y)
                var p = P(hp: 1)
                show(copy p.hp, if true { p.hp = 7; 0 } else { 0 })
                print(p.hp)
            }
            func show(_ a: Int, _ b: Int) {}
            struct P(var hp: Int)
            """
        try expectLowering(of: source, toMatch: "copy-before-change", seeing: standInPrelude)
    }

    @Test func `a call's arguments are computed left to right, each into its temporary, before the call`() throws {
        let source = """
            func main() { pair(shown(1), shown(2)) }
            func pair(_ a: Int, _ b: Int) {}
            func shown(_ n: Int) -> Int { copy n }
            """
        try expectLowering(of: source, toMatch: "computed-arguments")
    }

    @Test func `an access is addressed where the body of its call, or of one that it makes, may keep the address`()
        throws {
        // `show` takes a pointer, and keeps no address of `x` in it.
        let source = """
            func main() {
                var x = 1
                let p = unsafe ptr(to: mutable x)
                let q = kept(mutable x)
                stashThrough(x)
                show(x, p)
            }
            func kept(_ x: mutable &Int) -> *Int { unsafe ptr(to: x) }
            func stashThrough(_ x: &Int) { stash(x) }
            func stash(_ x: &Int) { unsafe keep(ptr(to: x)) }
            func show(_ x: &Int, _ p: *Int) {}
            extern(c) func keep(_ p: *Int)
            """
        try expectLowering(of: source, toMatch: "addressed-accesses")
    }

    @Test func `an operand is read first where the body of a later call, or of one that it makes, calls C`() throws {
        // `same` changes no place, so `x` is read where it is added to its result.
        let source = """
            func main() {
                let x = 1
                let first = x + tickThrough()
                let second = pair(x, tick())
                let third = [x, unsafe cTick()]
                let last = x + same(unsafe ptr(to: x))
            }
            func tickThrough() -> Int { tick() }
            func tick() -> Int { unsafe cTick() }
            func pair(_ a: Int, _ b: Int) -> Int { a + b }
            func same(_ p: *Int) -> Int { unsafe p.pointee }
            extern(c) func cTick() -> Int
            """
        try expectLowering(of: source, toMatch: "read-before-c-changes")
    }

    @Test func `a method lowers to a function that takes its receiver first, as its 'self' convention says`() throws {
        let source = """
            func main() {
                var e = E(hp: 3)
                e.hit(1)
                _ = e.alive()
                _ = e.loot()
            }
            struct E(var hp: Int) {
                func alive() -> Bool { hp > 0 }
                mutating func hit(_ damage: Int) { hp -= damage }
                consuming func loot() -> Int { hp }
            }
            """
        try expectLowering(of: source, toMatch: "methods")
    }

    @Test func `the program's table declares each function, by its ID in source order`() throws {
        let source = "func main() {\n    _ = double(1, by: true)\n}\nfunc double(_ n: Int, by: Bool) -> Int { n * 2 }"
        try expectLowering(of: source, toMatch: "functions")
    }

    @Test func `a function without a body keeps its ID, and leaves no gap among the bodies`() throws {
        // A C function has no body, and the program declares it before `main`.
        let program = try lowered("extern(c) func f()\nfunc main() {\n    unsafe f()\n}")
        let bodiless = try #require(program.functions.ids.first { program.functions[$0].name == "f()" })
        let main = try #require(program.product.main)

        // Lowering keeps both declarations and their IDs, and lowers the one body there is.
        #expect([bodiless, main] == [FunctionID(index: 0), FunctionID(index: 1)])
        #expect(program.definedFunctions.map(\.id) == [main])
    }

    @Test func `a function's parameters are its first locals, ahead of its temporaries`() throws {
        let source = "func main() {\n    _ = double(1)\n}\nfunc double(_ n: Int) -> Int { n * 2 }"
        try expectLowering(of: source, toMatch: "parameters")
    }

    @Test func `a function returns a Bool result as it returns an Int one`() throws {
        let source = "func main() {\n    _ = isZero(1)\n}\nfunc isZero(_ n: Int) -> Bool { n == 0 }"
        try expectLowering(of: source, toMatch: "bool-result")
    }

    @Test func `a 'return' of a local moves its value out as the result`() throws {
        let source = """
            func main() {
                _ = made()
            }
            func made() -> Stats {
                let s = Stats(hp: 7)
                return consume s
            }
            struct Stats(let hp: Int)
            """
        try expectLowering(of: source, toMatch: "return-local")
    }

    @Test func `a body's one expression, and a 'return' of a field, move their place out as the result`() throws {
        let source = """
            func main() {
                _ = given(Stats(hp: 1))
                let e = Enemy(stats: Stats(hp: 2))
                _ = stats(&e)
            }
            func given(_ s: Stats) -> Stats { consume s }
            func stats(_ e: &Enemy) -> Stats {
                let f = copy e
                return consume f.stats
            }
            struct Stats(let hp: Int)
            struct Enemy(let stats: Stats)
            """
        try expectLowering(of: source, toMatch: "returned-places")
    }

    @Test func `a 'return' of a Void value computes it, and returns nothing`() throws {
        try expectLowering(ofMain: "return print(1)", toMatch: "return-void-value", seeing: standInPrelude)
    }
}
