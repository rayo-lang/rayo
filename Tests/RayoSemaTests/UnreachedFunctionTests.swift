import RayoCheckedProgram
import RayoSema
import RayoSyntax
import Testing

/// The qualified names of the functions that `source`, checked beside `prelude`, keeps once the functions its `main`
/// doesn't reach are dropped, and of those it keeps a body for.
private func reached(
    _ source: String, prelude: String = "",
) -> (declared: [String], withBodies: [String]) {
    let checked = Checker.check(Parser.parse(source).file, seeing: Parser.parse(prelude).file, for: .host).program
    let program = checked.withoutUnreachedFunctions()
    let ids = program.functions.ids
    return (ids.map { program.functions[$0].qualifiedName }, ids.filter { program.bodies[$0] != nil }.map {
        program.functions[$0].qualifiedName
    })
}

struct UnreachedFunctionTests {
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

    @Test func `a library, which has no main, keeps no function`() {
        #expect(reached("func f() {\n    g()\n}\nfunc g() {}") == ([], []))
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
