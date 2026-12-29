import RayoDiagnostics
import RayoSema
import Testing

@Suite("The paths that other platforms' runs take through a 'static if'")
struct StaticIfPathTests {
    @Test(arguments: targets, ["macOS", "linux", "windows"])
    func `a value is read where one platform goes on with it and the others leave`(target: Target, platform: String) {
        let source = """
            func main() {
                var n = 0
                print(n)
                n = 1
                static if target.platform == .\(platform) {
                } else {
                    return
                }
                print(n)
            }
            """
        #expect(errors(source, for: target) == [])
    }

    @Test(arguments: targets, ["macOS", "linux", "windows"])
    func `a value is read where one platform replaces a struct whose 'deinit' reads it`(
        target: Target,
        platform: String,
    ) {
        let source = """
            struct Item(var id: Int, var k: Int) {
                deinit { print(k) }
            }
            func main() {
                var p = Item(id: 1, k: 0)
                print(p.k)
                p.k = 1
                static if target.platform == .\(platform) {
                    p = Item(id: 2, k: 5)
                }
                p.k = 2
                print(p.id)
            }
            """
        #expect(errors(source, for: target) == [])
    }

    // On Linux each run goes on past the branch, and prints the 1 on at least one way.
    @Test(arguments: targets, [
        "if c { n = 3 }",
        "if c { n = 3 } else { print(c) }",
        "while c { n = 3 }",
        "for i in 0..<3 where i > 1 { n = i }",
        "when &e { .a(x) { print(x)\nn = x } .b {} }",
        "_ = c && (if c { n = 3\ntrue } else { n = 4\nfalse })",
        "while true { if c { break }\nn = 3\nbreak }",
        "static if target.platform == .macOS { n = 3 }",
        "print(n)\nn = 3",
    ])
    func `a value is read where some run on another platform goes on with it`(target: Target, branch: String) {
        #expect(errors(onlyLinuxGoesOn(after: branch), for: target) == [])
    }

    // The 1 is replaced, or goes nowhere, on every way through the branch, and the other platforms leave before it.
    @Test(arguments: targets, [
        "n = 3",
        "unsafe { n = 3 }",
        "if c { n = 3 } else { n = 4 }",
        "if c { n = 3 } else if c { return } else { n = 4 }",
        "when &e { .a(x) { n = x } .b { n = 4 } }",
        "while true { n = 3\nif c { break } }",
        "while (if c { n = 3\nc } else { n = 4\nfalse }) {}",
        "while true { print(c) }",
        "static if target.platform == .linux { n = 3 }",
        "static if target.platform == .macOS { print(n) } else { n = 3 }",
        "n = 3\nprint(n)",
    ])
    func `a value that no run on another platform goes on with is never read`(target: Target, branch: String) {
        #expect(errors(onlyLinuxGoesOn(after: branch), for: target) == [.unreadValue(name: "n")])
    }

    @Test(arguments: targets, ["", "n = 5", "n = 5\nprint(n)"])
    func `code after a branch's 'return' changes nothing`(target: Target, unreached: String) {
        for (branch, unread) in [("", []), ("n = 3", [ErrorCode.unreadValue(name: "n")])] {
            let source = pathSource("""
                n = 1
                static if target.platform == .linux { \(branch) } else {
                    return
                    \(unreached)
                }
                print(n)
                """)
            #expect(errors(source, for: target) == unread, "after '\(branch)'")
        }
    }

    // Windows alone uses the value in its branch, and every platform assigns over it after.
    @Test(arguments: targets, [
        (branch: "print(n)\nn = 3\nprint(n)", unread: []),
        (branch: "n = 3\nprint(n)", unread: ["n"]),
        (branch: "if c { n = 3 }\nprint(n)", unread: []),
        (branch: "n = n + 1\nprint(n)", unread: []),
        (branch: "n += 1\nprint(n)", unread: []),
    ])
    func `a branch reads a value unless it assigns over it first`(
        target: Target,
        code: (branch: String, unread: [String]),
    ) {
        let source = pathSource("""
            n = 1
            static if target.platform == .windows { \(code.branch) }
            n = 2
            print(n)
            """)
        #expect(errors(source, for: target) == code.unread.map { .unreadValue(name: $0) })
    }

    // Windows uses part of the item, whose 'deinit' reads only where a run destroys it.
    @Test(arguments: targets, [
        (branch: "print(items[0].k)", unread: []),
        (branch: "print(items[i].k)", unread: []),
        (branch: "print(items[0].id)", unread: ["items[0].k"]),
        (branch: "print(items[1].k)", unread: ["items[0].k"]),
        (branch: "items[0] = Item(id: 3, k: 3)", unread: []),
        (branch: "items[i] = Item(id: 3, k: 3)", unread: []),
        (branch: "items[1] = Item(id: 3, k: 3)", unread: ["items[0].k"]),
        (branch: "items = [Item(id: 3, k: 3), Item(id: 4, k: 4)]", unread: []),
        (branch: "items[0].k = 3\nitems[0] = Item(id: 3, k: 3)", unread: ["items[0].k"]),
    ])
    func `a branch reads a part of an element that it names or whose 'deinit' it runs`(
        target: Target,
        code: (branch: String, unread: [String]),
    ) {
        let source = """
            struct Item(var id: Int, var k: Int) { deinit { print(k) } }
            func change(_ items: mutable &[2 of Item], _ i: UInt) {
                _ = i
                items[0].k = 1
                static if target.platform == .windows { \(code.branch) }
                items[0].k = 2
            }
            func main() {
                var items = [Item(id: 1, k: 0), Item(id: 2, k: 0)]
                change(mutable items, 1)
                print(items[0].id + items[0].k + items[1].id + items[1].k)
            }
            """
        #expect(errors(source, for: target) == code.unread.map { .unreadValue(name: $0) })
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

    // Each use changes the name as it computes an argument, so the call reads only the value it has then.
    @Test(arguments: [
        (name: "n", use: "print(show(&n, unsafe { n = 0\n5 }))"),
        (name: "n", use: "add(mutable n, unsafe { n = 0\n5 })"),
        (name: "t", use: "print(t.plus(unsafe { t = Tally(n: 0)\n5 }))"),
    ])
    func `a branch reads what it lends to a call once every argument is computed`(code: (name: String, use: String)) {
        let source = orderSource(changing: code.name, in: code.use)
        #expect(errors(source, for: targets[0]) == [.unreadValue(name: code.name)])
    }

    @Test(arguments: targets)
    func `a value that only one platform's branch assigns is reported there alone`(target: Target) {
        let source = pathSource("static if target.platform == .linux { n = 1 }\nn = 2\nprint(n)")
        #expect(errors(source, for: target) == (target.platform == .linux ? [.unreadValue(name: "n")] : []))
    }

    @Test(arguments: targets)
    func `a value that only a branch no platform takes reads is never read`(target: Target) {
        let source = pathSource("""
            n = 1
            static if target.platform == .linux {} else static if target.platform == .linux { print(n) }
            """)
        #expect(errors(source, for: target) == [.unreadValue(name: "n")])
    }

    @Test(arguments: targets, [
        (branch: ".windows { print(r) }", unread: []),
        (branch: ".windows { return\nprint(r) }", unread: ["r"]),
        (branch: ".linux {} else static if target.platform == .linux { print(r) }", unread: ["r"]),
    ])
    func `a name for a place is read only where some platform's run reads through it`(
        target: Target,
        code: (branch: String, unread: [String]),
    ) {
        let source = pathSource("ref let r = &n\nstatic if target.platform == \(code.branch)")
        #expect(errors(source, for: target) == code.unread.map { .unreadValue(name: $0) })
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

/// The source of a program that assigns `n` before a `static if`, where only Linux comes to the end, once its run has
/// taken `branch`, and prints `n` after it.
private func onlyLinuxGoesOn(after branch: String) -> String {
    pathSource("n = 1\nstatic if target.platform == .linux {\n\(branch)\n} else { return }\nprint(n)")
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
