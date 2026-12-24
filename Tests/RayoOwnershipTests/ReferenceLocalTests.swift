import Testing

/// The struct whose parts the tests borrow, and a function that changes what it is lent.
private let declarations = """
    struct Enemy(var hit: Hit, var slots: [2 of Int])
    func bump(_ n: mutable &Int) { n += 1 }
    """

/// The errors of a `main` that runs `body`, whose first line is the source's second, each followed by its notes.
private func errors(inMain body: borrowing String) throws -> [String] {
    try errors(in: "func main() {\n\(body)\n}\n\(declarations)")
}

/// The line that gives a test's body an enemy to borrow.
private let enemy = "    var e = Enemy(hit: Hit(damage: 2), slots: [3, 4])"

struct ReferenceLocalTests {
    @Test(arguments: [
        "    var a = 1\n    ref let b = &a\n    _ = a + b",
        "\(enemy)\n    ref let h = &e.hit\n    _ = e.hit.damage + h.damage + e.slots[0]",
        "\(enemy)\n    ref let x = &e.slots[1]\n    ref let y = &e.slots[1]\n    _ = x + y + e.slots[1]",
        "\(enemy)\n    ref let h = &e.hit\n    ref let d = &h.damage\n    _ = d + h.damage + e.hit.damage",
        "\(enemy)\n    let c = true\n    ref let v = if c { &e.slots[0] } else { &e.slots[1] }\n    _ = v + e.slots[0]",
    ])
    func `a place can be read while a 'ref let' refers to it`(body: borrowing String) throws {
        #expect(try errors(inMain: body) == [])
    }

    @Test func `a borrowed parameter can be read while a 'ref let' refers to it, or to a part of it`() throws {
        let source = """
            func main() {
                let e = Enemy(hit: Hit(damage: 1), slots: [2, 3])
                let n = 4
                _ = total(e, n)
            }
            func total(_ e: &Enemy, _ n: &Int) -> Int {
                ref let h = &e.hit
                ref let first = &e.slots[0]
                ref let m = &n
                return h.damage + first + m + n
            }
            \(declarations)
            """
        #expect(try errors(in: source) == [])
    }

    // The checks don't know which element an index in a local names, so the borrow is of the whole array.
    @Test(arguments: [
        ("_ = a[0] + a[i] + x", [String]()),
        (
            "a[0] = 5\n    show(x)",
            ["5:5: error[E0313]: 'a[0]' can't change while 'a' is borrowed", "4:17: note: borrowed here"],
        ),
    ])
    func `an array can be read, and not changed, while a 'ref let' refers to an element at an index in a local`(
        statements: borrowing String,
        expected: borrowing [String],
    ) throws {
        let locals = "    var a = [1, 2]\n    let i: UInt = 1\n    ref let x = &a[i]"
        #expect(try errors(inMain: "\(locals)\n    \(statements)") == copy expected)
    }

    @Test(arguments: [
        (
            "    var a = 1\n    ref let b = &a\n    a = 5\n    show(b)",
            ["4:5: error[E0313]: 'a' can't change while 'a' is borrowed", "3:17: note: borrowed here"],
        ),
        (
            "    var a = 1\n    ref let b = &a\n    bump(mutable a)\n    show(b)",
            ["4:18: error[E0313]: 'a' can't change while 'a' is borrowed", "3:17: note: borrowed here"],
        ),
        (
            "\(enemy)\n    ref let h = &e.hit\n    let t = consume e\n    _ = h.damage + t.hit.damage",
            ["4:13: error[E0314]: 'e' can't be moved while 'e.hit' is borrowed", "3:17: note: borrowed here"],
        ),
        (
            "    var a = 1\n    ref let b = &a\n    ref let d = &b\n    a += 1\n    _ = d + a",
            ["5:5: error[E0313]: 'a' can't change while 'a' is borrowed", "3:17: note: borrowed here"],
        ),
    ])
    func `a change or a move of a place is reported where a 'ref let' of it, or of a part of it, is used later`(
        body: borrowing String,
        expected: borrowing [String],
    ) throws {
        #expect(try errors(inMain: body) == copy expected)
    }

    @Test(arguments: [
        "    var a = 1\n    ref let b = &a\n    show(b)\n    a = 5\n    show(a)",
        "    var a = 1\n    while a < 3 {\n        ref let b = &a\n        show(b)\n        a += 1\n    }",
        "\(enemy)\n    ref let h = &e.hit\n    show(h)\n    let t = consume e\n    show(t.hit)",
    ])
    func `a place can change or move once the 'ref let' of it was last used`(body: borrowing String) throws {
        #expect(try errors(inMain: body) == [])
    }

    @Test func `a 'ref let' of an 'if' borrows the place of each branch`() throws {
        let body = """
                let c = true
                var a = 1
                var b = 2
                ref let v = if c { &a } else { &b }
                b = 3
                _ = v + a + b
            """
        #expect(try errors(inMain: body) == [
            "6:5: error[E0313]: 'b' can't change while 'b' is borrowed",
            "5:36: note: borrowed here",
        ])
    }

    // One branch borrows through another `ref let`, whose borrow lasts as long as this one is used.
    @Test(arguments: [
        ("&n", "show(d)\n    e.hit.damage = 2", [String]()),
        ("&e.slots[1]", "show(d)\n    e.hit.damage = 2", []),
        (
            "&n",
            "e.hit.damage = 2\n    show(d)",
            [
                "7:5: error[E0313]: 'e.hit.damage' can't change while 'e.hit' is borrowed",
                "5:17: note: borrowed here",
            ],
        ),
    ])
    func `a 'ref let' of an 'if' keeps the borrow that one branch makes through another 'ref let'`(
        otherwise: borrowing String,
        statements: borrowing String,
        expected: borrowing [String],
    ) throws {
        let body = """
            \(enemy)
                let c = false
                let n = 5
                ref let h = &e.hit
                ref let d = if c { &h.damage } else { \(otherwise) }
                \(statements)
                show(n)
                show(e.hit)
            """
        #expect(try errors(inMain: body) == copy expected)
    }

    @Test func `a move that conflicts with the borrow of each branch is reported once, with a note for each`() throws {
        let body = """
            \(enemy)
                let c = true
                ref let v = if c { &e.hit } else { &e.hit }
                let w = consume e
                _ = v.damage + w.hit.damage
            """
        #expect(try errors(inMain: body) == [
            "5:13: error[E0314]: 'e' can't be moved while 'e.hit' is borrowed",
            "4:24: note: borrowed here",
            "4:40: note: borrowed here",
        ])
    }

    @Test(arguments: [
        (
            "    var a = 1\n    ref let b = &a\n    _ = consume b",
            "4:9: error[E0316]: can't move 'b', which refers to a place; write 'copy' before it to take a copy",
        ),
        (
            "\(enemy)\n    ref let h = &e.hit\n    _ = consume h.damage",
            "4:9: error[E0317]: can't move 'h.damage' out of 'h', which refers to a place; write 'copy' before it to "
                + "take a copy",
        ),
    ])
    func `a move out of a 'ref let' is reported, with the copy to write`(
        body: borrowing String,
        message: borrowing String,
    ) throws {
        #expect(try errors(inMain: body) == [copy message])
    }
}
