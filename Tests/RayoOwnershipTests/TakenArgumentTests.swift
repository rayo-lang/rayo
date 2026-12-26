import Testing

/// What the tests' calls take their arguments from, and the functions, methods and initializers they call.
private let declarations = """
    enum State { case idle, struck(Hit, Int) }
    struct Pair(var first: Hit, var second: Hit)
    struct Builder(var count: Int, var hit: Hit) {
        consuming func finish(_ count: Int) -> Int { self.count + count }
        consuming func finish(beside other: &Builder) -> Int { count + other.count }
        consuming func finish(with other: Builder) -> Int { count + other.count }
        consuming func finish(into other: mutable &Builder) { other.count = count }
    }
    func make(_ n: Int) -> Builder { Builder(count: n, hit: Hit(damage: n)) }
    func grow(_ b: mutable &Builder) -> Int {
        b.count += 1
        return b.count
    }
    func take(_ b: Builder, _ n: Int) -> Int { b.count + n }
    func take(_ b: Builder, beside n: &Int) -> Int { b.count + n }
    func take(_ n: Int, _ b: Builder) -> Int { b.count + n }
    """

/// The errors of a `main` that makes `p`, then runs `body`, whose first line is the source's third, each followed by
/// its notes.
private func errors(inMain body: borrowing String) throws -> [String] {
    try errors(in: "func main() {\n    var p = make(1)\n    \(body)\n}\n\(declarations)")
}

@Suite("Arguments that a call takes")
struct TakenArgumentTests {
    @Test(arguments: [
        "_ = p.finish(p.count)",
        "_ = take(consume p, p.count)",
    ])
    func `a call copies each value it is passed before it takes the place that holds it`(call: String) throws {
        #expect(try errors(inMain: call) == [])
    }

    @Test(arguments: [
        "_ = Pair(first: consume p.hit, second: Hit(damage: p.hit.damage))",
        "_ = Shot(range: p.hit.damage, hit: consume p.hit)",
        "_ = State.struck(consume p.hit, p.hit.damage)",
    ])
    func `an initializer and an enum case take their values as any call does`(call: String) throws {
        #expect(try errors(inMain: call) == [])
    }

    // The place is only worked out as its argument is evaluated, so what the later ones do to it comes first.
    @Test(arguments: [
        "_ = p.finish(grow(mutable p))",
        "_ = take(consume p, unsafe {\n        _ = take(consume p, 1)\n        p = make(2)\n        1\n    })",
        "_ = take(consume p, if p.count > 0 { p.hit.damage } else { return })",
    ])
    func `a later argument may use the place that a call takes, change it or give it another value`(
        call: String,
    ) throws {
        #expect(try errors(inMain: call) == [])
    }

    // An `unsafe` block hands its position to its last expression, so the call takes what the block ends in.
    @Test(arguments: [
        "_ = take(unsafe {\n        let n = 1\n        show(n)\n        consume p\n    }, p.count)",
        "_ = (unsafe {\n        let n = 1\n        show(n)\n        consume p\n    }).finish(grow(mutable p))",
        "_ = take(unsafe {\n        let q = make(2)\n        consume q\n    }, p.count)",
    ])
    func `a call takes the place that an 'unsafe' block ends in consuming as it begins`(call: String) throws {
        #expect(try errors(inMain: call) == [])
    }

    @Test func `a value that a later argument gives the place is the one that the call takes`() throws {
        let body = "_ = take(consume p, unsafe {\n        p.count = 2\n        1\n    })\n    _ = p.count"
        #expect(try errors(inMain: body) == ["7:9: error[E0302]: 'p' was moved", "3:14: note: moved here"])
    }

    @Test func `a value read through a borrow of the place that a call takes is read before the call takes it`()
        throws {
        #expect(try errors(inMain: "ref let r = &p\n    _ = take(consume p, r.count)") == [])
    }

    @Test(arguments: [
        ("_ = p.finish(with: consume p)", ["3:24: error[E0302]: 'p' was moved", "3:9: note: moved here"]),
        (
            "_ = Pair(first: consume p.hit, second: consume p.hit)",
            ["3:44: error[E0302]: 'p.hit' was moved", "3:21: note: moved here"]
        ),
        (
            "_ = p.finish(with: Builder(count: 1, hit: consume p.hit))",
            [
                "3:9: error[E0309]: 'p.hit' was moved out of 'p', so 'p' can't be used as a whole",
                "3:47: note: moved here",
            ]
        ),
        // The inner call takes `p` as its argument is evaluated, so the outer one finds it moved.
        (
            "_ = take(consume p, take(consume p, 1))",
            ["3:14: error[E0302]: 'p' was moved", "3:30: note: moved here"]
        ),
        ("_ = take(p.finish(1), consume p)", ["3:27: error[E0302]: 'p' was moved", "3:14: note: moved here"]),
    ])
    func `a call can't take a place whose value is gone by then`(call: String, expected: [String]) throws {
        #expect(try errors(inMain: call) == expected)
    }

    @Test(arguments: [
        (
            "_ = p.finish(beside: &p)",
            ["3:9: error[E0314]: 'p' can't be moved while 'p' is borrowed", "3:26: note: borrowed here"]
        ),
        (
            "_ = take(consume p, beside: p.count)",
            ["3:14: error[E0314]: 'p' can't be moved while 'p.count' is borrowed", "3:33: note: borrowed here"]
        ),
        (
            "p.finish(into: mutable p)",
            [
                "3:5: error[E0312]: 'p' can't be used while 'p' is mutably borrowed",
                "3:28: note: mutably borrowed here",
            ]
        ),
        (
            "ref let r = &p\n    _ = p.finish(beside: r)",
            ["4:9: error[E0314]: 'p' can't be moved while 'p' is borrowed", "3:17: note: borrowed here"]
        ),
        (
            "let q = make(2)\n    _ = p.finish(beside: if q.count > 0 { &p } else { &q })",
            ["4:9: error[E0314]: 'p' can't be moved while 'p' is borrowed", "4:43: note: borrowed here"]
        ),
    ])
    func `a call can't take a place that it is also lent`(call: String, expected: [String]) throws {
        #expect(try errors(inMain: call) == expected)
    }
}
