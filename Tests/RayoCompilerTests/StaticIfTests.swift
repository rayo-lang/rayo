import Testing
@testable import RayoCompiler
import RayoDiagnostics
import RayoSema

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

    @Test(arguments: targets, ["macOS", "linux", "windows"])
    func `a field that one platform's branch assigns over is read where the others keep it, bare or after 'self.'`(
        target: Target,
        platform: String,
    ) {
        for field in ["hp", "self.hp", "hits[0]", "self.hits[0]"] {
            let source = boxSource("""
                \(field) = 1
                static if target.platform == .\(platform) {
                    \(field) = 2
                }
                """)
            #expect(errors(source, for: target) == [], "\(field) on \(platform)")
        }
    }

    @Test(arguments: targets, [
        (store: "hp = 1", use: "print(hp)"),
        (store: "hp = 1", use: "print(self.hp)"),
        (store: "hits = [1, 2]", use: "print(hits[0])"),
        (store: "hits = [1, 2]", use: "print(self.hits[0])"),
        (store: "hp = 1", use: "show()"),
        (store: "hp = 1", use: "self.show()"),
    ])
    func `a member of 'self' that one platform's branch uses reads it on every target, bare or after 'self.'`(
        target: Target,
        code: (store: String, use: String),
    ) {
        let source = boxSource("""
            \(code.store)
            static if target.platform == .windows { \(code.use) }
            self = Box(hp: 3, hits: [3, 4])
            """)
        #expect(errors(source, for: target) == [])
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
    func `a method that a branch calls under the name of the branch's own local uses 'self'`(target: Target) {
        let source = boxSource("""
            hp = 1
            static if target.platform == .windows {
                let show = 4
                print(show)
                show()
            }
            hp = 2
            """)
        #expect(errors(source, for: target) == [])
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

    @Test(arguments: targets, ["bad()", "self.bad()"])
    func `a method whose declaration failed may use 'self', so a branch's call of it reports nothing more`(
        target: Target,
        call: String,
    ) {
        let source = """
            struct Box(var hp: Int) {
                func bad(_ x: Missing) {}
                mutating func change() {
                    hp = 1
                    static if target.platform == .windows { \(call) }
                    hp = 2
                }
            }
            func main() {
                var box = Box(hp: 0)
                box.change()
                print(box.hp)
            }
            """
        let reported = errors(source, for: target)
        #expect(!reported.isEmpty)
        #expect(!reported.contains(.unreadValue(name: "self.hp")))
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

    // The value lies in an `Item`, whose 'deinit' reads it as an assignment over what holds the `Item` destroys that.
    @Test(arguments: targets, [
        (field: "item.hp", holder: "item = Item(hp: 3)"),
        (field: "self.item.hp", holder: "self.item = Item(hp: 3)"),
        (field: "item.hp", holder: "self = Shelf(item: Item(hp: 3), items: [Item(hp: 4)])"),
        (field: "items[0].hp", holder: "items = [Item(hp: 3)]"),
        (field: "self.items[0].hp", holder: "self.items = [Item(hp: 3)]"),
    ])
    func `a field is read where another platform destroys a value around it whose 'deinit' may read it`(
        target: Target,
        code: (field: String, holder: String),
    ) {
        for platform in ["macOS", "linux", "windows"] {
            let source = shelfSource("""
                \(code.field) = 1
                static if target.platform == .\(platform) { \(code.field) = 2 } else { \(code.holder) }
                """)
            #expect(errors(source, for: target) == [], "on \(platform)")
        }
    }

    // The 'deinit' of the pair that the other branch replaces reads the value first.
    @Test(arguments: targets, [
        "pair = Pair(a: 3, b: 4)\npair.a = 5",
        "self.pair = Pair(a: 3, b: 4)\nself.pair.a = 5",
        "if c { pair = Pair(a: 3, b: 4) }\nself.pair.a = 5",
    ])
    func `a field is read where another platform destroys the value around it before it assigns the field`(
        target: Target,
        branch: String,
    ) {
        #expect(errors(pairSource(elsewhere: branch), for: target) == [])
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

    // The other platforms leave the first field, or the first element, as it was.
    @Test(arguments: targets, [
        (store: "hp = 1", assignment: "self = Box(hp: 2, hits: [3, 4])", other: "hits = [5, 6]"),
        (store: "hits = [1, 2]", assignment: "hits = [3, 4]", other: "hits[1] = 5"),
        (store: "hits = [1, 2]", assignment: "self.hits = [3, 4]", other: "self.hits[1] = 5"),
    ])
    func `a value is read where another platform's branch assigns only a different part of it`(
        target: Target,
        code: (store: String, assignment: String, other: String),
    ) {
        let source = boxSource("""
            \(code.store)
            static if target.platform == .windows { \(code.assignment) } else { \(code.other) }
            """)
        #expect(errors(source, for: target) == [])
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

    @Test(arguments: [
        (assignment: "s.pointee = 2", unread: ["s"]),
        // The struct has no such field, so what the assignment means is an error for the other platform to report.
        (assignment: "s.missing = 2", unread: []),
    ])
    func `a struct's field that an untaken branch assigns isn't read, whatever its name`(
        code: (assignment: String, unread: [String]),
    ) {
        let source = """
            struct Cell(var pointee: Int)
            func main() {
                var s = Cell(pointee: 1)
                static if target.platform == .windows { \(code.assignment) }
            }
            """
        #expect(errors(source, for: targets[0]) == code.unread.map { .unreadValue(name: $0) })
    }

    @Test(arguments: ["p.pointee = 2", "p[0] = 2"])
    func `a pointer that an untaken branch assigns through is read`(assignment: String) {
        let source = mainSource("""
            var x = 1
            let p = unsafe ptr(to: mutable x)
            static if target.platform == .windows {
                unsafe { \(assignment) }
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
