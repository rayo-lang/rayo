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
}
