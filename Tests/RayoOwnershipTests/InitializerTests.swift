import Testing

/// What the ownership checks report in an `init` whose body is `body`, whose first line is the program's second.
private func errors(inInit body: String) throws -> [String] {
    try errors(in: """
        struct Point(var x: Int, var y: Int) { init(at n: Int) {
        \(body)
        }
            func sum() -> Int { self.x + self.y }
        }
        func take(_ n: Int) { _ = n }
        func look(_ point: &Point) { _ = point.x }
        enum Side { case left, right }
        func main() { take(Point(at: 1).x) }
        """)
}

struct `The 'self' of a struct's 'init'` {
    private static let missing = "error[E0336]: 'self' doesn't exist here, since 'self.init' hasn't run"
    private static let maybeMissing =
        "error[E0337]: 'self' may not exist here, since 'self.init' hasn't run on every path"
    private static let twice = "error[E0338]: 'self.init' has run already, and makes 'self' only once"
    private static let maybeTwice = "error[E0339]: 'self.init' may have run already, and makes 'self' only once"

    @Test(arguments: [
        ("take(self.x)", "2:6"), ("take(x)", "2:6"), ("take(self.sum())", "2:6"), ("take(sum())", "2:6"),
        ("self.x = 1", "2:1"), ("self = Point(x: 1, y: 2)", "2:1"), ("self.init(x: self.y, y: n)", "2:14"),
        ("look(self)", "2:6"), ("_ = copy self", "2:5"),
    ])
    func `doesn't exist before 'self.init'`(use: String, position: String) throws {
        let body = use.hasPrefix("self.init") ? use : "\(use)\nself.init(x: n, y: n)"
        #expect(try errors(inInit: body) == ["\(position): \(Self.missing)"])
    }

    @Test(arguments: [
        ("", "3:1", missing),
        ("if n == 1 { return }\nself.init(x: n, y: n)", "2:13", missing),
        ("if n == 1 { self.init(x: n, y: n) }", "3:1", maybeMissing),
        ("while n == 1 { self.init(x: n, y: n)\nbreak }", "4:1", maybeMissing),
    ])
    func `must exist on each path that returns`(body: String, position: String, error: String) throws {
        #expect(try errors(inInit: body) == ["\(position): \(error)"])
    }

    @Test(arguments: [
        ("self.init(x: n, y: n)\nself.init(x: n, y: n)", ["3:1: \(twice)"]),
        ("if n == 1 { self.init(x: n, y: n) }\nself.init(x: n, y: n)", ["3:1: \(maybeTwice)"]),
        ("while true { self.init(x: n, y: n)\nif n == 1 { return } }", ["2:14: \(maybeTwice)"]),
    ])
    func `is made at most once on each path`(body: String, expected: [String]) throws {
        #expect(try errors(inInit: body) == expected)
    }

    @Test(arguments: [
        "if n == 1 { self.init(x: n, y: n) } else { self.init(x: 0, y: n) }",
        "when Side.left { .left { self.init(x: n, y: n) }\n.right { self.init(x: 0, y: n) } }",
        "self.init(x: n, y: n)\nself = Point(x: sum(), y: self.x)\nself.x += 1",
        "self.init(x: n, y: n)\nlet old = consume self\nself = Point(x: old.x, y: 1)",
        "while true { if n == 1 { self.init(x: n, y: n)\nreturn } }",
    ])
    func `may be made on every path, and then changes as a 'var' does`(body: String) throws {
        #expect(try errors(inInit: body).isEmpty)
    }

    @Test(arguments: ["self.x = n\nself.y = 1", "self = Point(x: n, y: 1)"])
    func `may take another value for all of it, though no code reads the one that 'self.init' made`(
        change: String,
    ) throws {
        #expect(try errors(inInit: "self.init(x: 0, y: 0)\n\(change)").isEmpty)
    }

    @Test func `is still assigned a value that code must read, once it is made`() throws {
        #expect(try errors(inInit: "self.init(x: n, y: n)\nself.x = 1\nself.x = 2") == [
            "3:1: error[E0308]: the value assigned to 'self.x' is never read",
        ])
    }
}

// What the checks say of the `self` of an `init` that assigns it.
private let missing = "error[E0336]: 'self' doesn't exist here, since nothing has assigned it yet"
private let maybeMissing =
    "error[E0337]: 'self' may not exist here, since it isn't assigned on every path"
private let maybeMoved = "error[E0303]: 'self' may have been moved"
private let twice = "error[E0338]: 'self' is assigned already, and an 'init' assigns it only once"
private let maybeTwice =
    "error[E0339]: 'self' may be assigned already, and an 'init' assigns it only once"

struct `The 'self' of an enum's 'init'` {
    /// What the ownership checks report in the `init` of an enum, whose first line of `body` is the program's second.
    private func errors(inInit body: String) throws -> [String] {
        try RayoOwnershipTests.errors(in: """
            enum Load { case idle, busy(Int); init(_ n: Int) {
            \(body)
            }
                func isBusy() -> Bool { when &self { .idle { false }
                    .busy { true } } }
            }
            func look(_ load: &Load) { _ = load.isBusy() }
            func main() { _ = Load(1) }
            """)
    }

    @Test(arguments: [
        ("", ["3:1: \(missing)"]),
        ("if n == 1 { self = .idle }", ["3:1: \(maybeMissing)"]),
        ("if isBusy() { return }\nself = .idle", ["2:4: \(missing)"]),
        ("look(self)\nself = .idle", ["2:6: \(missing)"]),
        ("self = .idle\nif isBusy() { self = .busy(n) }", ["3:15: \(twice)"]),
        ("if n == 1 { self = .idle }\nself = .busy(n)", ["3:1: \(maybeTwice)"]),
        ("while n == 1 { self = .idle\nif isBusy() { return } }\nself = .idle",
         ["2:16: \(maybeTwice)", "4:1: \(maybeTwice)"]),
        ("if n == 1 { self = .idle } else { self = .busy(n) }\n_ = isBusy()", []),
    ])
    func `is assigned exactly once on each path, before any use of it`(body: String, expected: [String]) throws {
        #expect(try errors(inInit: body) == expected)
    }
}

struct `The 'self' of a number type's 'init', which an extension adds` {
    @Test(arguments: [
        ("", ["3:1: \(missing)"]),
        ("if n { self = 1 }", ["3:1: \(maybeMissing)"]),
        ("if isZero() { return }\nself = 1", ["2:4: \(missing)"]),
        ("take(self)\nself = 1", ["2:6: \(missing)"]),
        ("self = 1\nself = 2", ["3:1: \(twice)"]),
        ("if n { self = 1 }\nself = 2", ["3:1: \(maybeTwice)"]),
        ("while n { self = 1\nif isZero() { return } }\nself = 2", ["2:11: \(maybeTwice)", "4:1: \(maybeTwice)"]),
        ("self += 1\nself = 2", ["2:1: \(missing)"]),
        ("if n { self = 1 }\nself += 2", ["3:1: \(maybeMissing)"]),
        ("if n { self = 1\ntake(consume self) }\nself += 2", ["4:1: \(maybeMoved)", "3:6: note: moved here"]),
        ("if n { self = 1 } else { self = 2 }\n_ = isZero()", []),
        ("self = if n { 1 } else { 0 }\nself += 2", []),
    ])
    func `is assigned exactly once on each path, before any use of it`(body: String, expected: [String]) throws {
        let source = """
            extension Int { init(_ n: Bool) {
            \(body)
            }
                func isZero() -> Bool { self == 0 }
            }
            func take(_ n: Int) { _ = n }
            func main() { take(Int(true)) }
            """
        #expect(try errors(in: source) == expected)
    }
}
