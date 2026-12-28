import Testing

/// What the tests lend, and the functions they lend it to.
private let declarations = """
    struct Enemy(var hit: Hit, var hits: [2 of Hit]) {
        func plus(_ n: Int) -> Int { hit.damage + n }
        consuming func end() -> Hit { consume hit }
    }
    enum State { case idle, struck(Hit) }
    struct Scene(var state: State)
    func enemy(_ n: Int) -> Enemy { Enemy(hit: Hit(damage: n), hits: [Hit(damage: n), Hit(damage: n)]) }
    func scene() -> Scene { Scene(state: .struck(Hit(damage: 4))) }
    func rows() -> [1 of [2 of Hit]] { [[Hit(damage: 5), Hit(damage: 6)]] }
    func look(_ h: &Hit, _ n: Int) { _ = h.damage + n }
    func raise(_ h: mutable &Hit) -> Int {
        h.damage += 1
        return h.damage
    }
    func take(_ e: Enemy) -> Int { e.hit.damage }
    func reset(_ s: mutable &State) -> Int {
        s = .idle
        return 1
    }
    func add(_ h: &Hit, to sum: mutable &Hit) { sum.damage += h.damage }
    """

/// The errors of a `main` that runs `body`, whose first line is the source's fourth, each followed by its notes.
private func errors(inMain body: borrowing String) throws -> [String] {
    let locals = "    let c = true\n    var a = enemy(1)"
    return try errors(in: "func main() {\n\(locals)\n\(body)\n    look(a.hit, 1)\n    if c {}\n}\n\(declarations)")
}

@Suite("Values that are lent where they lie")
struct LentValueTests {
    @Test func `a subject lent from a temporary refers to it, so the temporary keeps the whole value`() throws {
        let source = """
            func main() {
                when &scene().state { .struck(h) { show(h) } else {} }
            }
            \(declarations)
            """
        #expect(try ended(in: source) == """
            func "main.main()"() -> Void {
              ref %0: State
              ref %1 h: Hit
              temp %2: Scene
              temp %3: UInt8
              temp %4: Bool
            bb0:
              declare %0
              declare %2
              %2 = call "main.scene()"()
              begin a0 read %2.0
              %0 = call builtin ptr(to: &State)(a0)
              depend %0 on a0
              declare %3
              %3 = operand read *%0.discriminant
              declare %4
              %4 = equal read %3, UInt8 1
              retire %3
              branch read %4, bb4, bb3
            bb1:
              return
            bb2:
              declare %1
              begin a1 read *%0.struck[0]
              retire %0
              %1 = call builtin ptr(to: &Hit)(a1)
              depend %1 on a1
              begin a2 read *%1
              retire %1
              _ = call "main.show(_: &Hit)"(a2)
              end a2
              end a1
              end a0
              retire %2
              goto bb1
            bb3:
              retire %0
              retire %4
              end a0
              retire %2
              goto bb1
            bb4:
              retire %4
              goto bb2
            }
            """)
    }

    @Test func `an argument that an 'if' lends refers to the place of the branch that runs`() throws {
        let source = """
            func main() {
                let c = true
                let a = Hit(damage: 1)
                let b = Hit(damage: 2)
                show(if c { &a } else { &b })
            }
            \(declarations)
            """
        #expect(try ended(in: source) == """
            func "main.main()"() -> Void {
              let %0 c: Bool
              let %1 a: Hit
              let %2 b: Hit
              temp ref %3: Hit
            bb0:
              declare %0
              %0 = operand true
              declare %1
              %1 = call "main.Hit(damage: Int)"(1)
              declare %2
              %2 = call "main.Hit(damage: Int)"(2)
              declare %3
              branch read %0, bb1, bb2
            bb1:
              retire %0
              begin a0 locate %1
              %3 = call builtin ptr(to: &Hit)(a0)
              depend %3 on a0
              goto bb4
            bb2:
              retire %0
              begin a1 locate %2
              %3 = call builtin ptr(to: &Hit)(a1)
              depend %3 on a1
              goto bb5
            bb3:
              begin a2 read *%3
              retire %3
              _ = call "main.show(_: &Hit)"(a2)
              end a2
              retire %1
              retire %2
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

    @Test func `a part read of an 'if' lies in a branch's place, or in the temporary that holds its value`() throws {
        // What a branch gives starts its life before the paths part, since it is read after they meet. The temporary
        // that it is a part of ends with the branch.
        let source = """
            func main() {
                let c = true
                let a = enemy(1)
                _ = (if c { a.hit } else { enemy(2).hit }).damage
                _ = (if c { enemy(3) } else { a }).hit.damage
            }
            \(declarations)
            """
        #expect(try ended(in: source) == """
            func "main.main()"() -> Void {
              let %0 c: Bool
              let %1 a: Enemy
              temp ref %2: Hit
              temp %3: Hit
              temp %4: Enemy
              temp ref %5: Enemy
              temp %6: Enemy
            bb0:
              declare %0
              %0 = operand true
              declare %1
              %1 = call "main.enemy(_: Int)"(1)
              declare %2
              declare %3
              branch read %0, bb1, bb2
            bb1:
              begin a0 locate %1.0
              %2 = call builtin ptr(to: &Hit)(a0)
              depend %2 on a0
              goto bb7
            bb2:
              declare %4
              %4 = call "main.enemy(_: Int)"(2)
              %3 = operand move %4.0
              retire %4
              begin a1 locate %3
              %2 = call builtin ptr(to: &Hit)(a1)
              depend %2 on a1
              goto bb8
            bb3:
              _ = operand read *%2.0
              retire %2
              retire %3
              declare %5
              declare %6
              branch read %0, bb4, bb5
            bb4:
              retire %0
              %6 = call "main.enemy(_: Int)"(3)
              begin a2 locate %6
              %5 = call builtin ptr(to: &Enemy)(a2)
              depend %5 on a2
              goto bb9
            bb5:
              retire %0
              begin a3 locate %1
              %5 = call builtin ptr(to: &Enemy)(a3)
              depend %5 on a3
              goto bb10
            bb6:
              _ = operand read *%5.0.0
              retire %1
              retire %5
              retire %6
              return
            bb7:
              end a0
              goto bb3
            bb8:
              end a1
              goto bb3
            bb9:
              end a2
              goto bb6
            bb10:
              end a3
              goto bb6
            }
            """)
    }

    @Test(arguments: [
        "_ = (if c { enemy(2).hits[0] } else { a.hit }).damage",
        "_ = (if c { copy a.hit } else { enemy(2).hits[0] }).damage",
        "let h = if c { enemy(2).hits[0] } else { copy a.hit }\n    look(h, 1)",
        "_ = (unsafe { _ = raise(mutable a.hit); enemy(2).hits[0] }).damage",
        "for h in unsafe { _ = raise(mutable a.hit); rows()[0] } { look(h, 1) }",
        // The branch that lends the array would keep the element, and the one that makes it can't give the element up.
        "_ = (if c { (if c { a } else { enemy(2) }).hits[0] } else { a.hit }).damage",
        "_ = (if c { (if c { enemy(2) } else { a }).hits[UInt(a.hit.damage)] } else { a.hit }).damage",
    ])
    func `a block can't give an element of its own temporary, which ends with it`(statement: String) throws {
        let found = try errors(inMain: "    \(statement)")
        #expect(found.count == 1)
        #expect(found.first?.hasSuffix(
            "error[E0315]: can't move an element out of an array; give the value it lies in a name first, "
                + "and copy it from there",
        ) == true)
    }

    // Finding the place reads nothing, so what runs after it may change the place, as where the place stands alone.
    @Test(arguments: [
        "look(if c { &a.hit } else { &b.hit }, raise(mutable a.hit))",
        "_ = (if c { a } else { b }).plus(raise(mutable a.hit))",
        "_ = (if c { a } else { b }).hits[UInt(raise(mutable a.hit)) % 2].damage",
        "for h in mutable a.hits { look(if c { &h } else { &b.hit }, raise(mutable h)) }",
        "add(if c { &a.hit } else { &b.hit }, to: mutable a.hits[0])",
    ])
    func `a place that an 'if' lends may change until the call that borrows it begins`(statement: String) throws {
        #expect(try errors(inMain: "    let b = enemy(2)\n    \(statement)") == [])
    }

    @Test func `a value is read where only the place that an 'if' lends leads to it`() throws {
        let body = "    var b = Hit(damage: 2)\n    look(b, 1)\n    look(if c { &a.hit } else { &b }, unsafe {"
            + "\n        b = Hit(damage: 3)\n        1\n    })"
        #expect(try errors(inMain: body) == [])
    }

    @Test func `a call can't change a place that an 'if' lends to it`() throws {
        let body = "    let b = enemy(2)\n    add(if c { &a.hit } else { &b.hit }, to: mutable a.hit)"
        #expect(try errors(inMain: body) == [
            "5:54: error[E0313]: 'a.hit' can't change while 'a.hit' is borrowed",
            "5:16: note: borrowed here",
        ])
    }

    @Test func `a place that an 'if' lends can't be read while it is mutably borrowed`() throws {
        let body = "    let b = enemy(2)\n    for h in mutable a.hits {"
            + "\n        look(if c { &a.hits[0] } else { &b.hit }, 1)\n        _ = raise(mutable h)\n    }"
        #expect(try errors(inMain: body) == [
            "6:21: error[E0312]: 'a.hits[0]' can't be used while 'a.hits' is mutably borrowed",
            "5:14: note: mutably borrowed here",
        ])
    }

    // Only the call needs the value, so the place may give it up and get another first, or get its first one. A branch
    // that lends another place may leave this one without a value.
    @Test(arguments: [
        "    look(if c { &a.hit } else { &b.hit }, unsafe {\n        let z = consume a\n        a = enemy(3)"
            + "\n        take(consume z)\n    })",
        "    let q: Hit\n    look(if c { &q } else { &b.hit }, unsafe {\n        q = Hit(damage: 3)\n        1\n    })",
        "    look(if c { &a.hit } else {\n        _ = take(consume a)\n        &b.hit\n    }, 1)"
            + "\n    a = enemy(4)",
        "    let q = enemy(5)\n    look(if c { &q.hit } else {\n        _ = take(consume q)\n        &b.hit\n    }, 1)",
        "    _ = (if c { if c { a } else { b } } else { b }).hits[unsafe {\n        _ = take(consume a)"
            + "\n        a = enemy(3)\n        1\n    }].damage",
    ])
    func `a place that an 'if' lends needs a value only where the call begins`(statements: String) throws {
        #expect(try errors(inMain: "    let b = enemy(2)\n\(statements)") == [])
    }

    @Test(arguments: [
        (
            "look(if c { &a.hit } else { &b.hit }, take(consume a))\n    a = enemy(3)",
            ["5:17: error[E0302]: 'a' was moved", "5:48: note: moved here"]
        ),
        (
            "look(if c { &a.hit } else { &b.hit }, if c { take(consume a) } else { 1 })\n    a = enemy(3)",
            ["5:17: error[E0303]: 'a' may have been moved", "5:55: note: moved here"]
        ),
        (
            "let q: Hit\n    look(if c { &q } else { &b.hit }, 1)\n    q = Hit(damage: 3)\n    look(q, 1)",
            ["6:17: error[E0304]: 'q' isn't initialized"]
        ),
        (
            "look(if c { if c { &a.hit } else { &b.hit } } else { &b.hit }, take(consume a))\n    a = enemy(3)",
            ["5:24: error[E0302]: 'a' was moved", "5:73: note: moved here"]
        ),
    ])
    func `a place that an 'if' lends without a value when the call begins is reported as the place alone would be`(
        statements: String,
        expected: [String],
    ) throws {
        #expect(try errors(inMain: "    let b = enemy(2)\n    \(statements)") == expected)
    }

    // The last program reads the place through two branches, one inside the other.
    @Test(arguments: [
        ("look(if c { &a.hit } else {\n        a = enemy(4)\n        &b.hit\n    }, 1)", "6:9"),
        (
            "_ = (if c { if c { a } else { b } } else {\n        a = enemy(4)\n        b\n    }).hit.damage",
            "6:9"
        ),
        (
            "_ = (if c { (if c { a } else {\n        a = enemy(4)\n        b\n    }).hit } else { b.hit }).damage",
            "6:9"
        ),
    ])
    func `a value that is assigned to a place on a path that lends another is never read`(
        statement: String,
        position: String,
    ) throws {
        let body = "    let b = enemy(2)\n    \(statement)\n    a = enemy(5)"
        #expect(try errors(inMain: body) == ["\(position): error[E0308]: the value assigned to 'a' is never read"])
    }

    // The payload's name borrows its subject, and stays used until the call that takes the payload's place returns.
    @Test func `a payload's name that a 'when' lends keeps its subject borrowed`() throws {
        let body = "    var s = scene().state\n"
            + "    look(when &s { .struck(h) { &h } else { &a.hit } }, reset(mutable s))"
        #expect(try errors(inMain: body) == [
            "5:71: error[E0313]: 's' can't change while 's' is borrowed",
            "5:15: note: borrowed here",
        ])
    }

    @Test(arguments: [
        "if c { a } else { enemy(2) }",
        "when &scene().state { .idle { a } else { enemy(2) } }",
        "unsafe { a }",
        "if c { if c { a } else { copy a } } else { enemy(2) }",
    ])
    func `a value can't be moved out of a place that a branch only lends`(value: String) throws {
        for taken in ["let h = (\(value)).hit", "let h = (\(value)).end()"] {
            #expect(try errors(inMain: "    \(taken)\n    look(h, 1)") == [
                "4:13: error[E0330]: can't move a value out of a place that a branch only lends; write 'copy' before "
                    + "the place to take a copy",
            ])
        }
    }

    @Test(arguments: [
        "if c { a } else { enemy(2) }",
        "if c { if c { a } else { copy a } } else { enemy(2) }",
        "unsafe { a }",
    ])
    func `a branch can't give up a value in a place that another branch only lends it`(value: String) throws {
        // The branch's value goes to a local, or to what an operation takes as it begins.
        for (start, end) in [("let h = if c { ", "\n    look(h, 1)"), ("_ = State.struck(if c { ", ")")] {
            let body = "    \(start)(\(value)).hit } else { Hit(damage: 3) }\(end)"
            #expect(try errors(inMain: body) == [
                "4:\(start.count + 5): error[E0330]: can't move a value out of a place that a branch only lends; "
                    + "write 'copy' before the place to take a copy",
            ])
        }
    }

    @Test(arguments: ["copy a", "enemy(3)"])
    func `a value can be moved out where every branch gives one of its own`(value: String) throws {
        for taken in [".hit", ".end()"] {
            let body = "    let h = (if c { \(value) } else { enemy(2) })\(taken)\n    look(h, 1)"
            #expect(try errors(inMain: body) == [])
        }
    }
}
