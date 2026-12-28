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

    // An `if` or a `when` hands its position to the arm that runs, so the call takes what the arm ends in consuming.
    @Test(arguments: [
        "_ = take(if p.count > 0 { consume p } else { make(3) }, p.count)",
        "_ = take(when State.idle { .idle { consume p } else { make(3) } }, p.count)",
        "_ = take(if p.count > 0 { consume p } else { make(3) }, grow(mutable p))",
        "_ = (if p.count > 0 { consume p } else { make(3) }).finish(p.count)",
        "_ = Shot(range: p.hit.damage, hit: if p.count > 0 { consume p.hit } else { Hit(damage: 3) })",
        "_ = Pair(first: if p.count > 0 { consume p.hit } else { Hit(damage: 3) }, second: Hit(damage: p.count))",
        "_ = State.struck(if p.count > 0 { consume p.hit } else { Hit(damage: 3) }, p.hit.damage)",
        "_ = take(unsafe { if p.count > 0 { consume p } else { make(3) } }, p.count)",
        "_ = take(if p.count > 0 { if p.count > 1 { make(3) } else { consume p } } else { consume p }, p.count)",
    ])
    func `a call takes the place that a branch ends in consuming as it begins`(call: String) throws {
        #expect(try errors(inMain: call) == [])
    }

    // A branch's own local ends with the branch, so its value leaves it there. Where only one branch gives the local it
    // consumes a value, or takes one from the place that another consumes, the call still finds each place's value.
    @Test(arguments: [
        "_ = take(if p.count > 0 {\n        let q = make(2)\n        consume q\n    } else { consume p }, p.count)",
        "_ = take(when State.idle {\n        .struck(h, n) { Builder(count: n, hit: consume h) }"
            + "\n        .idle { consume p }\n    }, 1)",
        "let q: Builder\n    _ = take(if p.count > 0 {\n        q = make(2)\n        consume q"
            + "\n    } else { consume p }, 1)",
        "_ = take(if p.count > 0 { consume p } else {\n        _ = take(consume p, 1)\n        make(3)\n    }, 1)",
        "_ = take(if p.count > 0 { consume p } else { make(3) }, if p.count > 1 { 1 } else { return })",
        "while p.count > 0 {\n        _ = take(if p.count > 1 { consume p } else { make(3) }, p.count)"
            + "\n        p = make(0)\n    }",
    ])
    func `each branch may consume a place that only it leaves with a value`(statements: String) throws {
        #expect(try errors(inMain: statements) == [])
    }

    @Test(arguments: [
        // The call takes the value that the later argument gives the place, where the branch runs.
        (
            "_ = take(if p.count > 0 { consume p } else { make(3) }, unsafe {\n        p = make(2)\n        1\n    })",
            ["7:9: error[E0303]: 'p' may have been moved", "3:31: note: moved here"]
        ),
        (
            "_ = take(if p.count > 0 { consume p } else {\n        p = make(2)\n        consume p\n    }, p.count)",
            ["7:9: error[E0302]: 'p' was moved", "3:31: note: moved here", "5:9: note: moved here"]
        ),
        (
            "_ = take(if p.count > 0 { consume p } else {\n        _ = take(consume p, 1)\n        make(3)\n    }, 1)",
            ["7:9: error[E0302]: 'p' was moved", "3:31: note: moved here", "4:18: note: moved here"]
        ),
    ])
    func `a place that a branch consumes holds no value after the call`(call: String, expected: [String]) throws {
        #expect(try errors(inMain: "\(call)\n    _ = p.count") == expected)
    }

    @Test(arguments: [
        (
            "_ = p.finish(with: if p.count > 0 { consume p } else { make(3) })",
            ["3:41: error[E0302]: 'p' was moved", "3:9: note: moved here"]
        ),
        (
            "_ = (if p.count > 0 { consume p } else { make(3) }).finish(with: consume p)",
            ["3:70: error[E0303]: 'p' may have been moved", "3:27: note: moved here"]
        ),
        (
            "_ = (if p.count > 0 { consume p } else { make(3) }).finish(with: if p.count > 1 { make(4) }"
                + " else { consume p })",
            ["3:104: error[E0303]: 'p' may have been moved", "3:27: note: moved here"]
        ),
        (
            "_ = (if p.count > 0 { consume p } else { consume p }).finish(with: if p.count > 1 { make(4) }"
                + " else { consume p })",
            ["3:106: error[E0302]: 'p' was moved", "3:27: note: moved here", "3:46: note: moved here"]
        ),
        (
            "_ = take(if p.count > 0 { consume p } else { make(3) }, take(consume p, 1))",
            ["3:31: error[E0302]: 'p' was moved", "3:66: note: moved here"]
        ),
        (
            "_ = (if p.count > 0 { consume p } else { make(3) }).finish(beside: &p)",
            ["3:27: error[E0314]: 'p' can't be moved while 'p' is borrowed", "3:72: note: borrowed here"]
        ),
        (
            "(if p.count > 0 { make(3) } else { consume p }).finish(into: mutable p)",
            [
                "3:40: error[E0312]: 'p' can't be used while 'p' is mutably borrowed",
                "3:74: note: mutably borrowed here",
            ]
        ),
    ])
    func `a call can't take a place in a branch that it also takes or is lent`(
        call: String,
        expected: [String],
    ) throws {
        #expect(try errors(inMain: call) == expected)
    }

    @Test(arguments: [
        (
            "consume b",
            "7:31: error[E0301]: can't move the borrowed parameter 'b'; write 'copy' before it to take a copy"
        ),
        (
            "consume r",
            "7:31: error[E0316]: can't move 'r', which refers to a place; write 'copy' before it to take a copy"
        ),
    ])
    func `a branch can't consume a place that doesn't own its value`(taken: String, expected: String) throws {
        let source = """
            func main() {
                let p = make(1)
                f(p)
            }
            func f(_ b: &Builder) {
                ref let r = &b
                _ = take(if b.count > 0 { \(taken) } else { make(3) }, r.count)
            }
            """
        #expect(try errors(in: "\(source)\n\(declarations)") == [expected])
    }

    // The call reads a branch's place only where that branch ran, and only what the later arguments leave there.
    @Test(arguments: [
        (
            "_ = take(if p.count > 0 { consume p } else {\n        p = make(2)\n        make(3)\n    }, 1)",
            ["4:9: error[E0308]: the value assigned to 'p' is never read"]
        ),
        (
            "let q = make(2)\n    _ = take(if p.count > 0 { consume p } else {\n        p = make(2)\n        consume q"
                + "\n    }, 1)",
            ["5:9: error[E0308]: the value assigned to 'p' is never read"]
        ),
        (
            "let q: Builder\n    _ = take(if p.count > 0 {\n        q = make(2)\n        consume q\n    } else {"
                + "\n        q = make(4)\n        make(3)\n    }, 1)",
            ["8:9: error[E0308]: the value assigned to 'q' is never read"]
        ),
        (
            "let c = p.count > 0\n    p = make(2)\n    _ = take(if c { consume p } else { make(3) },"
                + " unsafe {\n        p = make(4)\n        1\n    })",
            ["4:5: error[E0308]: the value assigned to 'p' is never read"]
        ),
    ])
    func `a value that no branch's path gives the call is reported`(statements: String, expected: [String]) throws {
        #expect(try errors(inMain: statements) == expected)
    }

    @Test func `a move through the reference that the branches give their places to takes the value of each`() throws {
        let source = """
            func main() {
                let c = true
                let p = Hit(damage: 1)
                _ = Shot(range: 1, hit: if c { consume p } else { Hit(damage: 2) })
            }
            """
        #expect(try ended(in: source) == """
            func "main.main()"() -> Void {
              let %0 c: Bool
              let %1 p: Hit
              temp taken ref %2: Hit
              temp %3: Hit
            bb0:
              declare %0
              %0 = operand true
              declare %1
              %1 = call "main.Hit(damage: Int)"(1)
              declare %2
              declare %3
              branch read %0, bb1, bb2
            bb1:
              retire %0
              begin a0 locate %1
              %2 = call builtin ptr(to: &Hit)(a0)
              depend %2 on a0
              goto bb4
            bb2:
              retire %0
              %3 = call "main.Hit(damage: Int)"(2)
              begin a1 locate %3
              %2 = call builtin ptr(to: &Hit)(a1)
              depend %2 on a1
              goto bb5
            bb3:
              _ = call "main.Shot(range: Int, hit: Hit)"(1, move *%2)
              retire %1
              retire %2
              retire %3
              return
            bb4:
              end a0
              goto bb3
            bb5:
              end a1
              goto bb3
            }
            """)
    }

    @Test func `a value that a later argument gives the place is the one that the call takes`() throws {
        let body = "_ = take(consume p, unsafe {\n        p.count = 2\n        1\n    })\n    _ = p.count"
        #expect(try errors(inMain: body) == ["7:9: error[E0302]: 'p' was moved", "3:14: note: moved here"])
    }

    // The branch of the outer call holds a call of its own, whose branch consumes the same place.
    @Test func `a value that a later argument gives the place is taken where a call in a branch takes it too`() throws {
        let call = """
            _ = take(if p.count > 0 { consume p } else {
                    _ = take(if p.count < 0 { consume p } else { make(2) }, 0)
                    make(3)
                }, unsafe {
                    p = make(4)
                    1
                })
            """
        #expect(try errors(inMain: call) == [])
        #expect(try errors(inMain: "\(call)\n    show(p.count)") == [
            "10:10: error[E0303]: 'p' may have been moved",
            "3:31: note: moved here",
        ])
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
