import RayoDiagnostics
import RayoSema
import Testing

/// The targets that don't take a branch for Windows.
private let otherTargets = targets.filter { $0.platform != .windows }

@Suite("Leaving a 'static if' branch that the target doesn't take")
struct StaticIfExitTests {
    @Test(arguments: targets, ["return", "if c { return }"])
    func `a value of a plain local ends where a branch returns, so it is never read`(target: Target, leave: String) {
        let source = localSource("""
            n = 1
            static if target.platform == .windows { \(leave) }
            n = 2
            """)
        #expect(errors(source, for: target) == [.unreadValue(name: "n")])
    }

    @Test(arguments: targets, ["break", "continue", "return", "if c { break }", "if c { continue }"])
    func `a value of a pass's own local ends where a branch leaves the pass, so it is never read`(
        target: Target,
        leave: String,
    ) {
        let source = localSource("""
            while c {
                var x = 0
                print(x)
                x = 1
                static if target.platform == .windows { \(leave) }
                x = 2
                print(x)
            }
            """)
        #expect(errors(source, for: target) == [.unreadValue(name: "x")])
    }

    // No code reads the value where the jump goes, on any platform.
    @Test(arguments: otherTargets, ["break", "continue", "if c { break }", "if c { continue }"])
    func `a value that no code reads after a loop's pass is never read where a branch leaves the pass`(
        target: Target,
        jump: String,
    ) {
        let source = """
            func run(_ unused: Int, _ c: Bool) {
                let x = 1
                var n = 0
                while c {
                    n = 1
                    static if target.platform == .windows { \(jump) }
                    n = 2
                    print(n)
                }
            }
            func main() { run(1, true) }
            """
        let unread = [ErrorCode.unreadParameter(drop: DropStatement(.bare, dropping: "unused"))]
            + ["x", "n", "n"].map { .unreadValue(name: $0) }
        #expect(errors(source, for: target) == unread)
    }

    // The 1 goes on to no code on any platform, though one of them leaves the 'static if' early.
    @Test(arguments: otherTargets, [
        "n = 3\nreturn",
        "n = 3\nif c { return }",
        "unsafe { n = 3 }\nif c { return }",
        "if c { n = 3\nreturn }",
        "if c { unsafe { n = 3 }\nreturn }",
        "if c { n = 3\nreturn }\nif c { n = 4\nreturn }",
    ])
    func `a value that a branch assigns over before it leaves is never read`(target: Target, branch: String) {
        let source = changeSource("""
            n = 1
            static if target.platform == .windows {
                \(branch)
            }
            n = 2
            """)
        #expect(errors(source, for: target) == [.unreadValue(name: "n")])
    }

    @Test(arguments: targets, [
        "while c { break }",
        "while c { if c { continue } }",
        "for i in 0..<3 where i > 1 { print(i)\nbreak }",
        "while c { unsafe { break } }",
    ])
    func `a jump of a loop inside a branch leaves only that loop`(target: Target, loop: String) {
        let source = localSource("""
            while c {
                n = 1
                static if target.platform == .windows { \(loop) }
                n = 2
                print(n)
            }
            """)
        #expect(errors(source, for: target) == [.unreadValue(name: "n")])
    }

    @Test(arguments: targets)
    func `a branch that leaves is no use of a name for a place`(target: Target) {
        let unused = localSource("""
            ref let r = &n
            static if target.platform == .windows { if c { return } }
            """)
        #expect(errors(unused, for: target) == [.unreadValue(name: "r")])

        // The place is free to change once no code uses the name.
        let changed = localSource("""
            ref let r = &n
            print(r)
            while c {
                n = 1
                static if target.platform == .windows { if c { break } }
            }
            """)
        #expect(errors(changed, for: target) == [])
    }

    @Test(arguments: otherTargets)
    func `a value that ends where every run of the other platforms' branch leaves is never read`(target: Target) {
        let source = localSource("""
            n = 1
            static if target.platform == .windows { return } else { n = 2 }
            """)
        #expect(errors(source, for: target) == [.unreadValue(name: "n")])
    }

    @Test(arguments: otherTargets, ["break", "continue"])
    func `a jump outside every loop in a branch that isn't taken leaves nothing`(target: Target, jump: String) {
        let source = changeSource("n = 1\nstatic if target.platform == .windows { \(jump) }\nn = 2")
        #expect(errors(source, for: target) == [.unreadValue(name: "n")])
    }
}

/// The source of a program that runs `body` as a function that may change its caller's `n`, which the caller reads
/// after. The body may read `c`.
private func changeSource(_ body: String) -> String {
    """
    func change(_ n: mutable &Int, _ c: Bool) {
        _ = c
    \(body)
    }
    func main() {
        var n = 0
        change(mutable n, true)
        print(n)
    }
    """
}

/// The source of a program that runs `body` in a function that reads its own local `n` before the body and after it.
/// The body may read `c`.
private func localSource(_ body: String) -> String {
    """
    func run(_ c: Bool) {
        _ = c
        var n = 0
        print(n)
    \(body)
        print(n)
    }
    func main() { run(true) }
    """
}
