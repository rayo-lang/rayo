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

    // Each use changes the name as it computes a value, once it has found the place or copied the argument before that.
    @Test(arguments: [
        (name: "p", use: "p.pointee = unsafe { p = q\n5 }"),
        (name: "p", use: "p[0] = unsafe { p = q\n5 }"),
        (name: "p", use: "p[0] += unsafe { p = q\n5 }"),
        (name: "p", use: "p[unsafe { p = q\n0 }] = 5"),
        (name: "p", use: "print(p.advanced(by: unsafe { p = q\n0 }).pointee)"),
        (name: "i", use: "a[i] += unsafe { i = 0\n5 }"),
        (name: "n", use: "print(sum(n, unsafe { n = 0\n5 }))"),
    ])
    func `a branch reads what finds a place, and an argument it copies, before the code after`(
        code: (name: String, use: String),
    ) {
        #expect(errors(orderSource(changing: code.name, in: code.use), for: targets[0]) == [])
    }

    @Test(arguments: targets)
    func `a value that only one platform's branch assigns is reported there alone`(target: Target) {
        let source = pathSource("static if target.platform == .linux { n = 1 }\nn = 2\nprint(n)")
        #expect(errors(source, for: target) == (target.platform == .linux ? [.unreadValue(name: "n")] : []))
    }

    @Test(arguments: targets, ["ref let r = &n", "ref let q = &n\nref let r = &q"])
    func `a place can't change on any platform while one platform's branch may still read it by name`(
        target: Target,
        names: String,
    ) {
        let source = pathSource("""
            \(names)
            n = 2
            static if target.platform == .windows { print(r) }
            print(n)
            """)
        #expect(errors(source, for: target) == [.changedWhileBorrowed(name: "n", borrowed: "n")])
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

/// The source of a program that gives the local `name` a value, which nothing reads but `use`, what Windows runs next.
private func orderSource(changing name: String, in use: String) -> String {
    let (value, next) = [
        "p": ("unsafe ptr(to: mutable x)", "q"),
        "i": ("1", "0"),
        "n": ("1", "2"),
        "t": ("Tally(n: 1)", "Tally(n: 2)"),
    ][name]!
    return """
        struct Tally(var n: Int) { func plus(_ m: Int) -> Int { n + m } }
        func sum(_ a: Int, _ b: Int) -> Int { a + b }
        func show(_ a: &Int, _ b: Int) -> Int { a + b }
        func add(_ a: mutable &Int, _ b: Int) { a += b }
        func main() {
            var x = 1
            var y = 2
            let q = unsafe ptr(to: mutable y)
            var p = q
            var i: UInt = 0
            var n = 0
            var a = [1, 2]
            var t = Tally(n: 0)
            print(x + y + a[i] + n + t.n)
            print(unsafe p.pointee)
            \(name) = \(value)
            static if target.platform == .windows { unsafe { \(use) } }
            \(name) = \(next)
            print(a[i] + n + t.n)
            print(unsafe p.pointee)
        }
        """
}
