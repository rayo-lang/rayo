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

    @Test(arguments: targets, [
        "let hp = 4\nprint(hp)",
        "for hp in 0..<3 { print(hp) }",
        "when E.a(4) { .a(hp) { print(hp) } .b {} }",
        "when E.a(4) { .a(hp) where hp > 1 { print(hp) } else {} }",
        "let show = 4\nprint(show)",
        "label()",
        "Box.label()",
    ])
    func `a branch's own local or a static function that it names is no use of 'self'`(target: Target, use: String) {
        let source = boxSource("""
            hp = 1
            static if target.platform == .windows { \(use) }
            hp = 2
            """)
        #expect(errors(source, for: target) == [.unreadValue(name: "self.hp")])
    }

    @Test(arguments: targets)
    func `a function that a branch calls under the name of a local around it is no use of the local`(target: Target) {
        let source = """
            func show() {}
            func main() {
                let show = 1
                static if target.platform == .windows { show() }
            }
            """
        #expect(errors(source, for: target) == [.unreadValue(name: "show")])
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
        ["hp = 2", "hp = 3", "hp = 4"],
        ["self.hp = 2", "self.hp = 3", "self.hp = 4"],
        ["hp = 2", "self.hp = 3", "hp = 4"],
    ])
    func `a field that every platform's branch assigns over is never read, bare or after 'self.'`(
        target: Target,
        assignments: [String],
    ) {
        let source = boxSource("""
            hp = 1
            static if target.platform == .macOS {
                \(assignments[0])
            } else static if target.platform == .linux {
                \(assignments[1])
            } else {
                \(assignments[2])
            }
            """)
        #expect(errors(source, for: target) == [.unreadValue(name: "self.hp")])
    }

    @Test(arguments: ["hp", "self.hp"])
    func `a field is never read where the other platforms assign over the struct that holds it`(field: String) {
        let source = boxSource("""
            hp = 1
            static if target.platform == .macOS {
                \(field) = 2
            } else {
                self = Box(hp: 3, hits: [0, 0])
            }
            """)
        #expect(errors(source, for: targets[0]) == [.unreadValue(name: "self.hp")])
    }

    @Test(arguments: [
        "pair.a = 5\npair = Pair(a: 3, b: 4)",
        "if c { pair.a = 6 }\npair.a = 5\nself.pair = Pair(a: 3, b: 4)",
    ])
    func `a field that another platform assigns before it destroys the value around it is never read`(branch: String) {
        #expect(errors(pairSource(elsewhere: branch), for: targets[2]) == [.unreadValue(name: "self.pair.a")])
    }

    @Test(arguments: targets)
    func `a struct that every platform's branch assigns over is never read, though it has a 'deinit'`(target: Target) {
        let source = shelfSource("""
            item = Item(hp: 1)
            static if target.platform == .windows { self.item = Item(hp: 2) } else { item = Item(hp: 3) }
            """)
        #expect(errors(source, for: target) == [.unreadValue(name: "self.item")])
    }

    // A 'return' ends the local, whose own 'deinit' is no code that reads it, as where the function's end destroys it.
    @Test(arguments: targets, [
        (declaration: "var box = Box(hp: 0, hits: [0, 0])", place: "box.hp", value: "1"),
        (declaration: "var item = Item(hp: 0)", place: "item", value: "Item(hp: 1)"),
    ])
    func `a part of a local that ends with the function is never read where a branch returns before it assigns`(
        target: Target,
        code: (declaration: String, place: String, value: String),
    ) {
        let source = """
            struct Box(var hp: Int, var hits: [2 of Int])
            struct Item(var hp: Int) { deinit { print(hp) } }
            func show(_ box: &Box) { print(box.hp + box.hits[0]) }
            func show(_ item: &Item) { print(item.hp) }
            func change(_ c: Bool) {
                \(code.declaration)
                show(\(code.place.prefix { $0 != "." }))
                \(code.place) = \(code.value)
                static if target.platform == .windows {
                    if c { return }
                    \(code.place) = \(code.value)
                } else {
                    _ = c
                    \(code.place) = \(code.value)
                }
                show(\(code.place.prefix { $0 != "." }))
            }
            func main() { change(true) }
            """
        #expect(errors(source, for: target) == [.unreadValue(name: code.place)])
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

    @Test(arguments: targets)
    func `a value that one platform's branch assigns, and no code reads after, is reported on every target`(
        target: Target,
    ) {
        // Linux assigns the 2 over the 1, which the others leave as it is, and no code reads either.
        let source = mainSource("var x = 1\nstatic if target.platform == .linux {\n    x = 2\n}")
        let unread = target.platform == .linux ? ["x", "x"] : ["x"]
        #expect(errors(source, for: target) == unread.map { .unreadValue(name: $0) })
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

/// The source of a program that runs `body` as a method that may change its `self`, whose fields `main` reads after.
private func boxSource(_ body: String) -> String {
    """
    struct Box(var hp: Int, var hits: [2 of Int]) {
        mutating func change() {
    \(body)
        }
        func show() { print(hp + hits[0]) }
        static func label() {}
    }
    enum E { case a(Int), b }
    func main() {
        var box = Box(hp: 0, hits: [0, 0])
        box.change()
        print(box.hp)
        print(box.hits[0])
    }
    """
}

/// The source of a program that runs `body` as a method that may change its `self`, whose fields hold values with a
/// `deinit`, and which `main` reads after.
private func shelfSource(_ body: String) -> String {
    """
    struct Item(var hp: Int) { deinit { print(hp) } }
    struct Shelf(var item: Item, var items: [1 of Item]) {
        mutating func change() {
    \(body)
        }
    }
    func main() {
        var shelf = Shelf(item: Item(hp: 0), items: [Item(hp: 0)])
        shelf.change()
        print(shelf.item.hp + shelf.items[0].hp)
    }
    """
}

/// The source of a program that assigns a field of a pair with a `deinit`, and then again on Windows, where the other
/// platforms run `branch`, which may read `c`.
private func pairSource(elsewhere branch: String) -> String {
    """
    struct Pair(var a: Int, var b: Int) { deinit { print(a + b) } }
    struct Holder(var pair: Pair) {
        mutating func change(_ c: Bool) {
            _ = c
            self.pair.a = 1
            static if target.platform == .windows {
                self.pair.a = 2
            } else {
                \(branch)
            }
        }
    }
    func main() {
        var holder = Holder(pair: Pair(a: 0, b: 0))
        holder.change(true)
        print(holder.pair.a + holder.pair.b)
    }
    """
}
