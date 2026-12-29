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
    ])
    func `a value that no run on another platform goes on with is never read`(target: Target, branch: String) {
        #expect(errors(onlyLinuxGoesOn(after: branch), for: target) == [.unreadValue(name: "n")])
    }

    @Test(arguments: targets, ["", "n = 5"])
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

    // One run takes the same platform's branch at both, so none leaves with the 1 and none goes on with it.
    @Test(arguments: targets.filter { $0.platform != .linux })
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

/// The source of a program that assigns `n` before a `static if`, where only Linux comes to the end, once its run has
/// taken `branch`, and prints `n` after it.
private func onlyLinuxGoesOn(after branch: String) -> String {
    pathSource("n = 1\nstatic if target.platform == .linux {\n\(branch)\n} else { return }\nprint(n)")
}
