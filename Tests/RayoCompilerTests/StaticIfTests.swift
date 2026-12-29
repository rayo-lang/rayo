import Testing
@testable import RayoCompiler
import RayoDiagnostics
import RayoSema

/// A target of each platform `rayoc` builds for.
private let targets = [
    Target(platform: .macOS, architecture: .arm64), Target(platform: .linux, architecture: .x86_64),
    Target(platform: .windows, architecture: .x86_64),
]

/// The errors the compiler's front end reports for `source` where it compiles for `target`, in source order. The
/// program sees std's prelude, whose own `static if` takes each target's branch too.
private func errors(_ source: String, for target: Target) -> [ErrorCode] {
    let compiled = Compiler.parse([Array(source.utf8)])
        .validate(for: target)
    return compiled.diagnostics.inSourceOrder.map(\.code)
}

struct StaticIfTests {
    @Test(arguments: targets)
    func `a value that only one platform's branch reads is unread on the others`(target: Target) {
        let source = mainSource("""
            let x = 1
            static if target.platform == .windows {
            } else static if target.platform == .linux {
                print(x)
            }
            """)
        #expect(errors(source, for: target) == (target.platform == .linux ? [] : [.unreadValue(name: "x")]))
    }

    // A local can move into the branch that reads it, and a parameter can't, so the program is good on every platform.
    @Test(arguments: targets)
    func `a parameter that only one platform's branch reads is a warning on the others, and builds on each`(
        target: Target,
    ) throws {
        // Check the program, which must give a module to build.
        let source = """
            func main() { log(1) }
            func log(_ line: Int) {
                static if target.platform == .linux { print(line) }
            }
            """
        var found: [Diagnostic] = []
        _ = try Compiler.parse([Array(source.utf8)])
            .validate(for: target, as: .executable)
            .value(reporting: &found)

        // Linux alone reads the parameter.
        let warning = "2:12: warning[E0318]: the parameter 'line' is never read; write '_ = line' to drop it"
        #expect(found.map(\.description) == (target.platform == .linux ? [] : [warning]))
    }

    @Test(arguments: targets)
    func `a value that only one platform reads through a pointer is unread on the others`(target: Target) {
        // Linux alone points q at n, and reads the 5 through it.
        let source = mainSource("""
            var o = 3
            var n = 0
            var q = unsafe ptr(to: mutable o)
            print(n)
            print(unsafe q.pointee)
            static if target.platform == .linux { q = unsafe ptr(to: mutable n) }
            n = 5
            static if target.platform == .linux {
                print(unsafe q.pointee)
                n = 8
                print(n)
            }
            n = 6
            print(n)
            print(unsafe q.pointee)
            """)
        #expect(errors(source, for: target) == (target.platform == .linux ? [] : [.unreadValue(name: "n")]))
    }

    @Test(arguments: targets, [Target.Platform.macOS, .linux, .windows])
    func `a value is read through a pointer only where the branch that takes its address is the target's`(
        target: Target,
        platform: Target.Platform,
    ) {
        let source = mainSource("""
            var n = 0
            var q = 5
            var p = unsafe ptr(to: mutable q)
            print(unsafe p.pointee)
            static if target.platform == .\(platform.rawValue) {
                p = unsafe ptr(to: mutable n)
            }
            n = 1
            print(unsafe p.pointee)
            """)
        let unread = [ErrorCode.unreadValue(name: "n"), .unreadValue(name: "n")]
        #expect(errors(source, for: target) == (target.platform == platform ? [] : unread))
    }

    @Test(arguments: targets)
    func `a place may change once only another platform's branch uses a name for it`(target: Target) {
        let source = mainSource("""
            var n = 1
            ref let r = &n
            print(r)
            n = 2
            static if target.platform == .windows { print(r) }
            print(n)
            """)
        let borrowed = ErrorCode.changedWhileBorrowed(name: "n", borrowed: "n")
        #expect(errors(source, for: target) == (target.platform == .windows ? [borrowed] : []))
    }

    @Test(arguments: targets)
    func `a guard uses a name only where the target takes the branch that does`(target: Target) {
        let source = """
            enum E { case a(Int), b }
            func main() {
                let e = E.a(1)
                when &e {
                    .a(n) where unsafe {
                        static if target.platform == .windows { print(n) }
                        true
                    } {}
                    else {}
                }
            }
            """
        #expect(errors(source, for: target) == (target.platform == .windows ? [] : [.unreadValue(name: "n")]))
    }

    // A name that the guard alone uses needs no read in the body, and one that the body uses does.
    @Test(arguments: targets.filter { $0.platform != .windows }, [
        "unsafe { static if target.platform == .windows { print(n) }\ntrue } { print(n) }",
        "n > 0 { static if target.platform == .windows { print(n) } }",
    ])
    func `a name that only another platform's branch uses beside a guard is no error`(target: Target, arm: String) {
        let source = """
            enum E { case a(Int), b }
            func main() {
                let e = E.a(1)
                when &e {
                    .a(n) where \(arm)
                    else {}
                }
            }
            """
        #expect(errors(source, for: target) == [])
    }

    @Test(arguments: targets)
    func `a local that each platform's branch initializes is initialized after them`(target: Target) {
        let source = mainSource("""
            var x: Int
            static if target.platform == .macOS {
                x = 1
            } else static if target.platform == .linux {
                x = 2
            } else {
                x = 3
            }
            print(x)
            """)
        #expect(errors(source, for: target) == [])
    }

    // Each branch could change what a rule finds in the code around it: by what it reads, assigns, borrows, moves and
    // declares, or by where it leaves.
    @Test(arguments: targets, [
        "print(n)",
        "n = 3",
        "n += 3",
        "n = 3\nprint(n)",
        "if c { n = 3 }",
        "return",
        "if c { return }",
        "break",
        "if c { continue }",
        "while c { n = 3\nbreak }",
        "for n in 0..<3 { print(n) }",
        "when &e { .a(n) where n > 1 { print(n) } else { n = 4 } }",
        "unsafe { let n = 4\nprint(n) }",
        "print(r)",
        "item = Item(n: 3)",
        "item.n = 3",
        "_ = consume item",
        "unsafe { p.pointee = 3 }",
        "p = unsafe ptr(to: mutable n)",
        "undeclared(n)",
        "static if target.platform == .linux { print(n) } else { return }",
    ])
    func `a build is judged as the program with the taken branch in place of the 'static if'`(
        target: Target,
        branch: String,
    ) {
        // The program itself has only the errors of the two values that it stores over unread.
        #expect(errors(loopSource(""), for: target) == [.unreadValue(name: "n"), .unreadValue(name: "item.n")])

        let isWindows = target.platform == .windows
        for (staticIf, taken) in [
            ("static if target.platform == .windows {\n\(branch)\n}", isWindows ? branch : ""),
            ("static if target.platform != .windows {\nn = 7\n} else {\n\(branch)\n}", isWindows ? branch : "n = 7"),
        ] {
            #expect(errors(loopSource(staticIf), for: target) == errors(loopSource(taken), for: target), "\(staticIf)")
        }
    }
}

/// The source of a program whose `main` runs `body`.
private func mainSource(_ body: String) -> String {
    "func main() {\n\(body)\n}"
}

/// The source of a program that runs `body` in a loop, where each value that the pass stores before `body` is one that
/// `body` may read, replace or leave with, before the pass stores over it. The body may read `c` and `e`.
private func loopSource(_ body: String) -> String {
    """
    enum E { case a(Int), b }
    struct Item(var n: Int) { deinit { print(n) } }
    func run(_ c: Bool, _ e: &E) {
        when &e { .a(x) { print(x) } .b {} }
        var n = 0
        var k = 0
        var m = 0
        var item = Item(n: 0)
        var p = unsafe ptr(to: mutable m)
        print(n + item.n)
        while c {
            ref let r = &k
            print(r)
            k = 1
            n = 1
            item.n = 1
    \(body)
            n = 2
            item.n = 2
            print(unsafe p.pointee + n + k)
        }
    }
    func main() {
        let e = E.a(1)
        run(true, e)
    }
    """
}
