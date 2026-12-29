import RayoDiagnostics
import RayoSema
import Testing

@Suite("The paths that other platforms' runs take through a 'static if'")
struct StaticIfPathTests {
    // Linux leaves the 1 as it is, and the other platforms store over it.
    @Test(arguments: targets)
    func `a value is read after a 'static if' only where the target's own run goes on with it`(target: Target) {
        let source = pathSource("""
            n = 1
            static if target.platform == .linux {} else { n = 2 }
            print(n)
            """)
        #expect(errors(source, for: target) == (target.platform == .linux ? [] : [.unreadValue(name: "n")]))
    }

    // One run takes the same platform's branch at both, so none leaves with the 1 and none goes on with it.
    @Test(arguments: targets)
    func `a value that each platform replaces or leaves with at one 'static if' or another is never read`(
        target: Target,
    ) {
        let source = """
            func change(_ n: mutable &Int) {
                n = 1
                static if target.platform == .linux { n = 3 }
                static if target.platform == .linux { return }
                n = 2
            }
            func main() {
                var n = 0
                change(mutable n)
                print(n)
            }
            """
        #expect(errors(source, for: target) == [.unreadValue(name: "n")])
    }

    @Test(arguments: targets)
    func `a value that only one platform's branch assigns is reported there alone`(target: Target) {
        let source = pathSource("static if target.platform == .linux { n = 1 }\nn = 2\nprint(n)")
        #expect(errors(source, for: target) == (target.platform == .linux ? [.unreadValue(name: "n")] : []))
    }
}

/// The source of a program that runs `body` in a function that reads its own local `n` before the body. The body may
/// read `c` and `e`.
private func pathSource(_ body: String) -> String {
    """
    enum E { case a(Int), b }
    func run(_ c: Bool, _ e: &E) {
        _ = c
        when &e { .a(x) { print(x) } .b {} }
        var n = 0
        print(n)
    \(body)
    }
    func main() {
        let e = E.a(1)
        run(true, e)
    }
    """
}
