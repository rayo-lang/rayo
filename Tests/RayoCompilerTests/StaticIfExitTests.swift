import RayoDiagnostics
import RayoSema
import Testing

/// The targets that don't take a branch for Windows.
private let otherTargets = targets.filter { $0.platform != .windows }

@Suite("Leaving a 'static if' branch that the target doesn't take")
struct StaticIfExitTests {
    // The platform that leaves early hands the 1 on to the caller, or the loop's value to its next pass and the code
    // after it.
    @Test(arguments: targets, ["macOS", "linux", "windows"])
    func `a value is read where one platform's branch leaves with it and the others assign over it after the branch`(
        target: Target,
        platform: String,
    ) {
        for leave in ["return", "if c { return }", "unsafe { return }", "while c { return }"] {
            let source = changeSource("""
                n = 1
                static if target.platform == .\(platform) { \(leave) }
                n = 2
                """)
            #expect(errors(source, for: target) == [], "'\(leave)' on \(platform)")
        }

        for leave in ["break", "continue", "if c { break }", "if c { continue }"] {
            let source = localSource("""
                for i in 0..<3 {
                    n = i
                    static if target.platform == .\(platform) { \(leave) }
                    n = 7
                }
                """)
            #expect(errors(source, for: target) == [], "'\(leave)' on \(platform)")
        }
    }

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

    // A `break` goes on to the code after the loop, and a `continue` to the next pass, which reads nothing of `n`.
    @Test(arguments: otherTargets)
    func `a value is read where the code that a branch's jump goes to reads it`(target: Target) {
        for (jump, unread) in [("break", []), ("continue", [ErrorCode.unreadValue(name: "n")])] {
            let source = """
                func run() {
                    var n = 0
                    print(n)
                    while true {
                        n = 1
                        static if target.platform == .windows { \(jump) }
                        n = 2
                        print(n)
                    }
                    print(n)
                }
                func main() { run() }
                """
            #expect(errors(source, for: target) == unread, "'\(jump)'")
        }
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

    @Test(arguments: otherTargets, [
        "if c { n = 3 }\nreturn",
        "if c { return }\nn = 3",
        "if c { n = 3\nreturn }\nif c { return }",
        "while c { n = 3 }\nreturn",
    ])
    func `a value is read where some run of a branch leaves before it assigns over the value`(
        target: Target,
        branch: String,
    ) {
        let source = changeSource("""
            n = 1
            static if target.platform == .windows {
                \(branch)
            }
            n = 2
            """)
        #expect(errors(source, for: target) == [])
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

    // The branch that returns assigns one field and hands the others on.
    @Test(arguments: otherTargets, [
        (branch: "return", unread: []),
        (branch: "hp = 5\nreturn", unread: ["self.hp"]),
        (branch: "self.hp = 5\nreturn", unread: ["self.hp"]),
        (branch: "hits = [5, 6]\nreturn", unread: ["self.hits"]),
        (branch: "self = Box(hp: 5, hits: [6, 7])\nreturn", unread: ["self.hp", "self.hits"]),
    ])
    func `a branch that leaves reads each field that it doesn't assign over first`(
        target: Target,
        code: (branch: String, unread: [String]),
    ) {
        let source = """
            struct Box(var hp: Int, var hits: [2 of Int]) {
                mutating func change() {
                    hp = 1
                    hits = [1, 2]
                    static if target.platform == .windows { \(code.branch) }
                    hp = 2
                    self.hits = [3, 4]
                }
            }
            func main() {
                var box = Box(hp: 0, hits: [0, 0])
                box.change()
                print(box.hp + box.hits[0])
            }
            """
        #expect(errors(source, for: target) == code.unread.map { .unreadValue(name: $0) })
    }

    // Leaving destroys the item, whose 'deinit' reads its fields, and is no use of the item itself.
    @Test(arguments: otherTargets, [
        (store: "item.n = 1", branch: "return", after: "item.n = 2", unread: nil),
        (store: "item.n = 1", branch: "item.n = 3\nreturn", after: "item.n = 2", unread: "item.n"),
        (store: "item.n = 1", branch: "item = Item(n: 3)\nreturn", after: "item.n = 2", unread: nil),
        (store: "item = Item(n: 1)", branch: "return", after: "item = Item(n: 2)", unread: "item"),
    ])
    func `a 'deinit' reads the fields of a local that ends where a branch returns, and the local counts as unread`(
        target: Target,
        code: (store: String, branch: String, after: String, unread: String?),
    ) {
        let source = """
            struct Item(var n: Int) { deinit { print(n) } }
            func show(_ item: &Item) { print(item.n) }
            func change(_ c: Bool) {
                _ = c
                var item = Item(n: 0)
                show(item)
                \(code.store)
                static if target.platform == .windows { if c { \(code.branch) } }
                \(code.after)
                show(item)
            }
            func main() { change(true) }
            """
        #expect(errors(source, for: target) == (code.unread.map { [.unreadValue(name: $0)] } ?? []))
    }

    // The target gives the item away, so only the branch for Windows destroys it.
    @Test(arguments: otherTargets)
    func `a 'deinit' that runs only where a branch leaves reads a field`(target: Target) {
        let source = """
            struct Item(var n: Int) { deinit { print(n) } }
            func make(_ c: Bool) -> Item {
                _ = c
                var item = Item(n: 0)
                print(item.n)
                item.n = 1
                static if target.platform == .windows { if c { return Item(n: 3) } }
                item.n = 2
                return consume item
            }
            func main() { print(make(true).n) }
            """
        #expect(errors(source, for: target) == [])
    }

    @Test(arguments: targets, ["return", "break", "continue"])
    func `a value stored through a name for an element outlives the branch's exit`(target: Target, leave: String) {
        let source = localSource("""
            var a = [n, 2]
            for x in mutable a {
                x = 1
                static if target.platform == .windows { if c { \(leave) } }
                x = 2
            }
            print(a[0])
            """)
        #expect(errors(source, for: target) == [])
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
