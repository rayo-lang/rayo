import RayoCheckedModule
import RayoSema
import RayoSyntax
import RayoSyntaxTestSupport
import Testing

/// The qualified names of the functions that the checked program of `source`, checked beside `prelude`, keeps, and of
/// those it keeps a body for.
private func reached(
    _ source: String, prelude: String = "",
) -> (declared: [String], withBodies: [String]) {
    let input = ParsedModule([Parser.parse(source).file])
    let program = Checker.check(input, seeing: .init([Parser.parse(prelude).file], named: .std), for: .host).module
        .withoutUnreachedFunctions()
    let ids = program.functions.ids
    let declared = ids.map { program.functions[$0].qualifiedName }
    let withBodies = ids.filter { program.bodies[$0] != nil }.map { program.functions[$0].qualifiedName }
    return (declared, withBodies)
}

struct UnreachedFunctionTests {
    @Test func `library main is an ordinary function and cannot make other declarations unreachable`() {
        let file = Parser.parse("func main(_ n: Int) -> Int { n }\nfunc other() {}").file
        let checked = Checker.check(.init([file]), seeing: .init([], named: .std), for: .host, as: .library)

        #expect(checked.diagnostics.isEmpty)
        #expect(checked.module.main == nil)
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
        let kept = ["main.main()", "main.helper()", "std.f()", "std.g()"]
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

    @Test func `a function whose body is tainted is kept without a body where main calls it`() {
        let source = "func main() {\n    f()\n}\nfunc f() {\n    let flag: Bool = 1\n}\nfunc unused() {}"
        #expect(reached(source) == (["main.main()", "main.f()"], ["main.main()"]))
    }
}
