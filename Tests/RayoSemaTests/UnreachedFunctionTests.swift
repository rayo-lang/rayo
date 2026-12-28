import RayoCheckedModule
import RayoSema
import RayoSyntax
import RayoSyntaxTestSupport
import Testing

/// The qualified names of the functions that the checked program of `source`, checked beside `prelude`, keeps, and of
/// those it keeps a body for.
private func reached(
    _ source: borrowing String,
    prelude: borrowing String = "",
) -> (declared: [String], withBodies: [String]) {
    // Check the source, and drop what it doesn't reach.
    let input = ParsedModule([parseSource(source).file])
    let program = Checker.check(input, seeing: .init([parseSource(prelude).file], named: .std), for: .host).module
        .withoutUnreachedFunctions()

    // Name the functions that are left.
    let ids = program.functions.ids
    let declared = ids.map { program.functions[$0].qualifiedName }
    let withBodies = ids.filter { program.bodies[$0] != nil }.map { program.functions[$0].qualifiedName }
    return (declared, withBodies)
}

struct UnreachedFunctionTests {
    @Test func `library main is an ordinary function and cannot make other declarations unreachable`() {
        // No executable's `main` may take a parameter or return a value.
        let file = parseSource("func main(_ n: Int) -> Int { n }\nfunc other() {}").file
        let checked = Checker.check(.init([file]), seeing: .init([], named: .std), for: .host, as: .library)

        // The library has no entry point, and keeps both functions.
        #expect(checked.diagnostics.isEmpty)
        #expect(checked.module.product == .library)
        #expect(checked.module.withoutUnreachedFunctions().bodies.count == 2)
    }

    @Test func `the functions main reaches are kept, whichever module declares them, and the rest are dropped`() {
        let source = """
            func main() {
                helper()
            }
            func helper() {
                f()
            }
            func unused() {
                h()
            }
            """
        let prelude = "func f() {\n    g()\n}\nfunc g() {}\nfunc h() {\n    g()\n}"
        let kept = ["std.f()", "std.g()", "main.main()", "main.helper()"]
        #expect(reached(source, prelude: prelude) == (kept, kept))
    }

    @Test func `a library keeps every function because its callers may live in other modules`() {
        let kept = ["main.f()", "main.g()"]
        #expect(reached("func f() {\n    g()\n}\nfunc g() {}") == (kept, kept))
    }

    @Test func `a call reaches its function from wherever in a body it lies`() {
        let source = """
            func main() {
                var a: [2 of Int] = [value(), 0]
                a[index()] = value()
                while condition() {
                    if condition() { a[0] += value() } else { break }
                }
                let n = unsafe point(to: a)
                return
            }
            func index() -> UInt { 0 }
            func value() -> Int { 1 }
            func condition() -> Bool { false }
            func point(to a: &[2 of Int]) -> *Int { unsafe ptr(to: a[0]) }
            func unused() {}
            """
        let kept = ["main.main()", "main.index()", "main.value()", "main.condition()", "main.point(to: &[2 of Int])"]
        #expect(reached(source) == (kept, kept))
    }

    @Test func `a 'for' loop reaches what its bounds, its condition and its body call`() {
        let source = """
            func main() {
                for i in lower()..<upper() where passes(i) { body() }
            }
            func lower() -> Int { 0 }
            func upper() -> Int { 3 }
            func passes(_ n: Int) -> Bool { n > 1 }
            func body() {}
            func unused() {}
            """
        let kept = ["main.main()", "main.lower()", "main.upper()", "main.passes(_: Int)", "main.body()"]
        #expect(reached(source) == (kept, kept))
    }

    @Test func `a match reaches what its guards call, but for the last arm's, which nothing asks`() {
        // The patterns before the last arm take every value, so its guard can't decide anything.
        let source = """
            enum E { case a(Int), b }
            func main() {
                when E.a(1) {
                    .a(n) where isFirst(n) {}
                    .a(_) {}
                    .b {}
                    .a(n) where isLast(n) { body() }
                }
            }
            func isFirst(_ n: Int) -> Bool { n > 1 }
            func isLast(_ n: Int) -> Bool { n > 2 }
            func body() {}
            """
        #expect(reached(source).withBodies == ["main.main()", "main.isFirst(_: Int)", "main.body()"])
    }

    @Test func `a function whose body is tainted is kept without a body where main calls it`() {
        let source = "func main() {\n    f()\n}\nfunc f() {\n    let flag: Bool = 1\n}\nfunc unused() {}"
        #expect(reached(source) == (["main.main()", "main.f()"], ["main.main()"]))
    }

    @Test(arguments: [
        "let torch = Torch(id: 1)\n_ = torch.id",
        "_ = Torch(id: 1).id",
        "let lamp = Lamp(torch: Torch(id: 1))\nconsume lamp",
        "let all = [Torch(id: 1)]\n_ = all[0].id",
        "when Slot.full(Torch(id: 1)) {\n.full(_) {}\n.empty {}\n}",
    ])
    func `a body reaches the 'deinit' of each value it destroys, and what that 'deinit' calls`(body: String) {
        let source = """
            func main() {
                \(body)
            }
            struct Torch(let id: Int) { deinit { snuff() } }
            struct Lamp(let torch: Torch)
            enum Slot { case full(Torch), empty }
            struct Moth(let id: Int) { deinit { unused() } }
            func snuff() {}
            func unused() {}
            """
        #expect(reached(source).withBodies == ["main.main()", "main.Torch.deinit", "main.snuff()"])
    }

    @Test func `a pointer owns nothing, so a body that only holds one reaches no 'deinit'`() {
        let source = """
            extern(c) func stashed() -> *Torch
            func main() {
                let torch = unsafe stashed()
                _ = unsafe torch.advanced(by: 1)
            }
            struct Torch(let id: Int) { deinit {} }
            """
        #expect(reached(source).withBodies == ["main.main()"])
    }
}
