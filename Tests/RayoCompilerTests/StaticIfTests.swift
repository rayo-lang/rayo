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
    func `a local or a parameter that only one platform's branch reads is read on every target`(target: Target) {
        let source = """
            func show(_ n: Int) {
                static if target.platform == .windows {
                    print(n)
                }
            }
            func main() {
                let x = 1
                static if target.platform == .linux {
                } else static if target.platform == .macOS {
                    print(x)
                }
                show(2)
            }
            """
        #expect(errors(source, for: target) == [])
    }

    @Test(arguments: targets)
    func `an untaken branch reads what a local holds where the 'static if' stands`(target: Target) {
        let source = mainSource("""
            var x = 1
            x = 2
            static if target.platform == .windows {
                print(x)
            } else {
                print(x)
            }
            """)
        #expect(errors(source, for: target) == [.unreadValue(name: "x")])
    }

    @Test
    func `the place an untaken branch assigns isn't read, but a compound assignment's place and an index are`() {
        let source = mainSource("""
            var assigned = 1
            var added = 1
            var array = [1, 2]
            let index: UInt = 0
            static if target.platform == .windows {
                assigned = 2
                added += 1
                array[index] = 3
            }
            """)
        #expect(errors(source, for: targets[0]) == [.unreadValue(name: "assigned"), .unreadValue(name: "array")])
    }

    @Test
    func `a name an untaken branch declares is its own local after the declaration, the outer one before`() {
        let declaredFirst = mainSource("""
            let y = 3
            static if target.platform == .windows {
                let y = 4
                if true {
                    print(y)
                }
            }
            """)
        #expect(errors(declaredFirst, for: targets[0]) == [.unreadValue(name: "y")])

        let readFirst = mainSource("""
            let y = 3
            static if target.platform == .windows {
                print(y)
                let y = 4
                print(y)
            }
            """)
        #expect(errors(readFirst, for: targets[0]) == [])
    }

    @Test(arguments: targets)
    func `a value that one platform's branch assigns over is read where the others keep it`(target: Target) {
        for platform in ["macOS", "linux", "windows"] {
            for assignment in ["x = 2", "unsafe { x = 2 }", "if true {\n        x = 2\n    }"] {
                let source = mainSource("""
                    var x = 1
                    static if target.platform == .\(platform) {
                        \(assignment)
                    }
                    print(x)
                    """)
                #expect(errors(source, for: target) == [], "'\(assignment)' on \(platform)")
            }

            let field = """
                func main() {
                    var box = Box(n: 1)
                    static if target.platform == .\(platform) {
                        box.n = 2
                    }
                    print(box.n)
                }
                struct Box(var n: Int)
                """
            #expect(errors(field, for: target) == [], "a field on \(platform)")
        }
    }

    @Test(arguments: targets)
    func `a value that every platform's branch assigns over is never read`(target: Target) {
        let source = mainSource("""
            var x = 1
            static if target.platform == .macOS {
                x = 2
            } else static if target.platform == .linux {
                x = 3
            } else static if target.platform == .windows {
                x = 4
            }
            print(x)
            """)
        #expect(errors(source, for: target) == [.unreadValue(name: "x")])
    }

    @Test(arguments: targets, [
        "if c { return }",
        "if c { break }",
        "if c { continue }",
        "while c { return }",
        "while (if c { break } else { false }) {}",
        "while c { break }\nif c { break }",
        "static if target.platform == .windows { if c { break } }",
        "unsafe { if c { break } }",
        "print(if c { return } else { 1 })",
    ])
    func `a value is read where a branch may leave before it assigns over the value`(target: Target, leave: String) {
        // Each way out leads to code that reads n: the caller's, or the loop's next pass.
        let source = """
            func change(_ n: mutable &Int, _ c: Bool) {
                while true {
                    print(n)
                    n = 1
                    static if target.platform == .windows {
                        \(leave)
                        n = 3
                    } else {
                        n = 2
                    }
                }
            }
            func main() {
                var n = 0
                change(mutable n, true)
                print(n)
            }
            """
        #expect(errors(source, for: target) == [])
    }

    @Test(arguments: targets, [
        "while c { break }",
        "while c { if c { continue } }",
        "for i in 0..<3 { if i > 1 { break } }",
        "for i in 0..<3 where (if c { break } else { true }) { print(i) }",
        "while c { for i in 0..<3 { print(i) }\nbreak }",
    ])
    func `a jump inside a branch's own loop leaves the assignment after the loop to run`(
        target: Target,
        loop: String,
    ) {
        let source = """
            func change(_ n: mutable &Int, _ c: Bool) {
                n = 1
                static if target.platform == .windows {
                    \(loop)
                    n = 3
                } else {
                    _ = c
                    n = 2
                }
            }
            func main() {
                var n = 0
                change(mutable n, true)
                print(n)
            }
            """
        #expect(errors(source, for: target) == [.unreadValue(name: "n")])
    }

    @Test(arguments: targets)
    func `a value that ends with the function is never read where a branch returns before it assigns`(target: Target) {
        let source = """
            func change(_ c: Bool) {
                var n = 1
                static if target.platform == .windows {
                    if c { return }
                    n = 3
                } else {
                    n = 2
                }
                print(n)
            }
            func main() { change(true) }
            """
        #expect(errors(source, for: target) == [.unreadValue(name: "n")])
    }

    @Test(arguments: targets, ["break", "continue", "return"])
    func `a value that ends with a loop's pass is never read where a branch leaves the pass before it assigns`(
        target: Target,
        jump: String,
    ) {
        let source = """
            func change(_ c: Bool) {
                while c {
                    var n = 1
                    static if target.platform == .windows {
                        if c { \(jump) }
                        n = 3
                    } else {
                        n = 2
                    }
                    print(n)
                }
            }
            func main() { change(true) }
            """
        #expect(errors(source, for: target) == [.unreadValue(name: "n")])
    }

    @Test(arguments: targets)
    func `a struct that ends with the function is never read where a branch returns, though it has a 'deinit'`(
        target: Target,
    ) {
        let source = """
            struct Item(var n: Int) { deinit { print(n) } }
            func change(_ c: Bool) {
                var item = Item(n: 1)
                static if target.platform == .windows {
                    if c { return }
                    item = Item(n: 3)
                } else {
                    item = Item(n: 2)
                }
                print(item.n)
            }
            func main() { change(true) }
            """
        #expect(errors(source, for: target) == [.unreadValue(name: "item")])
    }

    // The 'deinit' that the return runs on the other platforms reads the 1.
    @Test(arguments: targets, ["item.n = 2", "item.n = 2\nprint(item.n)\nitem = Item(n: 4)"])
    func `a field is read by a 'deinit' where the other platforms return before they assign over its struct`(
        target: Target,
        assignment: String,
    ) {
        for platform in ["macOS", "linux", "windows"] {
            let source = """
                struct Item(var n: Int) { deinit { print(n) } }
                func change(_ c: Bool) {
                    _ = c
                    var item = Item(n: 0)
                    print(item.n)
                    item.n = 1
                    static if target.platform == .\(platform) {
                        \(assignment)
                    } else {
                        if c { return }
                        item = Item(n: 3)
                    }
                    print(item.n)
                }
                func main() { change(true) }
                """
            #expect(errors(source, for: target) == [], "on \(platform)")
        }
    }

    // The 1 reaches the code after the loop, or its next pass.
    @Test(arguments: targets, ["break", "continue"])
    func `a value of a local declared before the loop is read where a branch leaves the pass before it assigns`(
        target: Target,
        jump: String,
    ) {
        let source = """
            func change(_ c: Bool) {
                var n = 0
                while n < 5 {
                    n = 1
                    static if target.platform == .windows {
                        if c { \(jump) }
                        n = 3
                    } else {
                        _ = c
                        n = 2
                    }
                    print(n)
                }
                print(n)
            }
            func main() { change(true) }
            """
        #expect(errors(source, for: target) == [])
    }

    @Test(arguments: targets)
    func `a value of a local declared before the loop is never read where a branch returns before it assigns`(
        target: Target,
    ) {
        let source = """
            func change(_ c: Bool) {
                var n = 0
                while n < 5 {
                    n = 1
                    static if target.platform == .windows {
                        if c { return }
                        n = 3
                    } else {
                        _ = c
                        n = 2
                    }
                    print(n)
                }
            }
            func main() { change(true) }
            """
        #expect(errors(source, for: target) == [.unreadValue(name: "n")])
    }

    @Test(arguments: [targets[0], targets[1]])
    func `a branch that assigns before it returns leaves nothing of the value to read`(target: Target) {
        let source = """
            func change(_ n: mutable &Int, _ c: Bool) {
                n = 1
                static if target.platform == .windows {
                    n = 3
                    if c { return }
                    n = 4
                } else {
                    _ = c
                    n = 2
                }
            }
            func main() {
                var n = 0
                change(mutable n, true)
                print(n)
            }
            """
        #expect(errors(source, for: target) == [.unreadValue(name: "n")])
    }

    // The enum that holds the payload, and the 'deinit' of the struct, each read the value after the return.
    @Test(arguments: targets, [
        """
        when mutable e {
            .a(n) {
                n = 1
                static if target.platform == .windows { if c { return }
                    n = 3 } else { n = 2 }
            }
            .b {}
        }
        """,
        """
        var item = Item(n: 0)
        print(item.n)
        item.n = 1
        static if target.platform == .windows { if c { return }
            item = Item(n: 3) } else { item.n = 2 }
        print(item.n)
        """,
    ])
    func `a value that code after an early return may reach by another name is read`(target: Target, body: String) {
        let source = """
            enum E { case a(Int), b }
            struct Item(var n: Int) { deinit { print(n) } }
            func change(_ e: mutable &E, _ c: Bool) {
                _ = c
                when &e { .a(n) { print(n) } .b {} }
                \(body)
            }
            func main() {
                var e = E.a(0)
                change(mutable e, true)
                when &e { .a(n) { print(n) } .b {} }
            }
            """
        #expect(errors(source, for: target) == [])
    }

    @Test(arguments: targets)
    func `a value that one platform's branch assigns, and no code reads after, is reported on every target`(
        target: Target,
    ) {
        let source = mainSource("var x = 1\nstatic if target.platform == .linux {\n    x = 2\n}")
        #expect(errors(source, for: target) == [.unreadValue(name: "x")])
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

    @Test func `a pointer that an untaken branch assigns through is read`() {
        let source = mainSource("""
            var x = 1
            let p = unsafe ptr(to: mutable x)
            static if target.platform == .windows {
                unsafe { p.pointee = 2 }
            }
            """)
        #expect(errors(source, for: targets[0]) == [])
    }

    @Test func `an untaken branch's read is no use of the value, so the local needs none there`() {
        let source = mainSource("""
            let x: Int
            static if target.platform == .windows {
                x = 1
                print(x)
            } else {
                x = 2
            }
            print(x)
            """)
        #expect(errors(source, for: targets[0]) == [])
    }
}

/// The source of a program whose `main` runs `body`.
private func mainSource(_ body: String) -> String {
    "func main() {\n\(body)\n}"
}
