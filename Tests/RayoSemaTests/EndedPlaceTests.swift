import Testing

/// The declarations the tests' bodies use: a struct that isn't implicitly copyable, an enum that carries one, and what
/// borrows them.
private let declarations = """
    struct Hit(var damage: Int) {
        func isStrong() -> Bool { damage > 9 }
        mutating func grow() { damage += 1 }
    }
    struct Enemy(var hit: Hit, var hits: [2 of Hit])
    enum State { case idle, struck(Hit) }
    struct Scene(var state: State)
    func enemy() -> Enemy { Enemy(hit: Hit(damage: 1), hits: [Hit(damage: 2), Hit(damage: 3)]) }
    func state() -> State { .struck(Hit(damage: 4)) }
    func scene() -> Scene { Scene(state: state()) }
    func show(_ h: &Hit) {}
    func count(_ n: &Int) {}
    func bump(_ h: mutable &Hit) {}
    """

/// The errors of a `main` that declares `c`, `a` and `s`, and runs `statement`, each without its place.
private func errors(of statement: String) -> [String] {
    errorLines(
        inMain: "let c = true\nlet a = enemy()\nlet s = state()\n\(statement)\nprint(c)\nshow(&a.hit)",
        beside: declarations,
    ).map { line in
        String(line.drop { $0 != " " }.dropFirst())
    }
}

@Suite("Places that end with their block")
struct EndedPlaceTests {
    // The block's locals end with it, and what the block lends is used only after that, so no use may reach one.
    @Test(arguments: [
        ("show(if c {\nlet t = enemy()\n&t.hit\n} else { &a.hit })", "t.hit"),
        ("count(if c {\nlet t = 1\n&t\n} else { &a.hit.damage })", "t"),
        ("print((if c {\nlet t = enemy()\nt\n} else { a }).hits[0].damage)", "t"),
        ("print((unsafe {\nlet t = enemy()\nt.hit\n}).isStrong())", "t.hit"),
        ("print((unsafe {\nlet t = enemy()\nif c { t.hit } else { a.hit }\n}).isStrong())", "t.hit"),
        ("print((when consume s {\n.struck(h) {\nh\n}\n.idle { a.hit }\n}).isStrong())", "h"),
        ("for i in 0..<2 {\nshow(if c {\nlet t = enemy()\n&t.hits[UInt(i)]\n} else { &a.hit })\n}", "t.hits[UInt(i)]"),
        ("unsafe {\nshow(if c {\nlet t = enemy()\n&t.hit\n} else { &a.hit })\n}", "t.hit"),
        (
            "static if target.platform == .linux {} else {\nshow(if c {\nlet t = enemy()\n&t.hit\n} "
                + "else { &a.hit })\n}\nstatic if target.platform == .linux {\nshow(if c {\nlet t = enemy()\n&t.hit\n} "
                + "else { &a.hit })\n}",
            "t.hit",
        ),
    ])
    func `a block can't lend a place of its own local to the code after it`(statement: String, place: String) {
        #expect(errors(of: statement) == [ended(place)])
    }

    // A name for a part of another place ends when that place does: with the local that holds it, or with the `when`
    // whose subject is a temporary.
    @Test(arguments: [
        ("show(if c {\nlet t = enemy()\nref let q = &t.hit\n&q\n} else { &a.hit })", "q"),
        (
            "show(if c {\nlet t = enemy()\nref let q = if c { &t } else { &a }\nref let r = &q.hits\n&r[0]\n} "
                + "else { &a.hit })",
            "r[0]",
        ),
        (
            "show(if c {\nlet t = state()\nwhen &t {\n.struck(h) { &h }\n.idle { &a.hit }\n}\n} else { &a.hit })",
            "h",
        ),
        ("show(when &state() {\n.struck(h) { &h }\n.idle { &a.hit }\n})", "h"),
        ("show(when &scene().state {\n.struck(h) { &h }\n.idle { &a.hit }\n})", "h"),
    ])
    func `a block can't lend a name for a part of a value that ends with it`(statement: String, place: String) {
        #expect(errors(of: statement) == [ended(place)])
    }

    // A block's temporaries end with it, as its locals do.
    @Test(arguments: [
        ("when unsafe {\nprint(1)\n&scene().state\n} {\n.struck(h) { show(&h) }\n.idle {}\n}", "scene().state"),
        ("for h in unsafe {\nprint(1)\n&enemy().hits\n} { show(&h) }", "enemy().hits"),
    ])
    func `a block can't lend a place of its own temporary to the code after it`(statement: String, place: String) {
        #expect(errors(of: statement) == [ended(place)])
    }

    // The branch that lends what the part lies in lends the part, and the one that makes it gives the part up.
    @Test(arguments: [
        "print((unsafe {\nprint(1)\n(if c { a } else { enemy() }).hit\n}).isStrong())",
        "print((if c {\n(when &s { .struck(h) { a } .idle { enemy() } }).hit\n} else { a.hit }).isStrong())",
        "print((unsafe {\nprint(1)\n(if c { a } else { if c { enemy() } else { enemy() } }).hit\n}).isStrong())",
        "print((if c { (if c { scene() } else { t }).state } else { state() }) == .idle)",
        "print((if c { (unsafe {\nprint(1)\n(if c { b } else { [enemy()] })\n})[0].hit.damage } else { 1 }) + 1)",
    ])
    func `a block can give a part of a value that one branch makes and another lends`(statement: String) {
        #expect(errors(of: "let t = scene()\nlet b = [enemy()]\n\(statement)") == [])
    }

    @Test(arguments: [
        ("print((unsafe {\nprint(1)\n(if c {\nlet t = enemy()\nt\n} else { enemy() }).hit\n}).isStrong())", "t"),
        ("print((if c {\nlet t = enemy()\n(if c { t } else { enemy() }).hit\n} else { a.hit }).isStrong())", "t"),
    ])
    func `a block can't give a part of what a branch lends where that ends with the block`(
        statement: String,
        place: String,
    ) {
        #expect(errors(of: statement) == [ended(place)])
    }

    // An `unsafe` block that runs no statements is the expression in it, whose temporaries end with the statement.
    @Test(arguments: [
        "when unsafe { &scene().state } {\n.struck(h) { show(&h) }\n.idle {}\n}",
        "for h in unsafe &enemy().hits { show(&h) }",
    ])
    func `an 'unsafe' block that is one expression may lend a place of a temporary`(statement: String) {
        #expect(errors(of: statement) == [])
    }

    // A value that is copied or moved out of the local lies in the block's result, a use inside the block ends before
    // the local does, and a name for a part of another place lends that place.
    @Test(arguments: [
        "print((if c {\nlet t = enemy()\nconsume t\n} else { copy a }).hits[0].damage)",
        "print((unsafe {\nlet t = enemy()\ncopy t.hit\n}).isStrong())",
        "print((unsafe {\nlet t = 1\nt\n}) + 1)",
        "print(unsafe {\nlet t = enemy()\nt.hit.isStrong()\n})",
        "unsafe {\nlet t = enemy()\nshow(if c { &t.hit } else { &a.hit })\n}",
        "show(if c {\nlet t = 1\nprint(t)\n&a.hit\n} else { &a.hit })",
        "print((when &s {\n.struck(h) { h }\n.idle { a.hit }\n}).isStrong())",
        "show(if c {\nref let q = &a.hits[0]\n&q\n} else { &a.hit })",
        "for h in &a.hits {\nshow(if c { &h } else { &a.hit })\n}",
        "for h in &enemy().hits {\nshow(if c { &h } else { &a.hit })\n}",
        "print((if c { enemy().hit } else { a.hit }).isStrong())",
    ])
    func `a block can give a value of its own, or lend a place that outlives it`(statement: String) {
        #expect(errors(of: statement) == [])
    }

    // A call whose type its position gives still runs inside the block.
    @Test(arguments: [
        "let xs: [2 of Hit] = if c {\nlet t = Hit(damage: 5)\n(.init(repeating: t))\n} "
            + "else { .init(repeating: a.hit) }",
        "let xs: [2 of Hit] = unsafe {\nlet t = Hit(damage: 5);\n.init(repeating: t)\n}",
    ])
    func `a call in a block may use the block's local, though its type comes from outside`(statement: String) {
        #expect(errors(of: "\(statement)\nprint(xs[0].isStrong())") == [])
    }

    // The place stands where nothing would take it, which is what to report.
    @Test(arguments: [
        ("count(unsafe {\nlet t = enemy()\n&t.hit\n})", "E0213"),
        ("let _ = if c {\nlet t = enemy()\nt\n} else { enemy() }", "E0218"),
        ("(if c {\nlet t = enemy()\nt\n} else { enemy() })", "E0235"),
        ("let v: Bogus = if c {\nlet t = enemy()\nt\n} else { enemy() }", "E0205"),
        ("nope(if c {\nlet t = enemy()\nt\n} else { enemy() })", "E0206"),
        ("bump(if c {\nlet t = enemy()\nt.hit\n} else { a.hit })", "E0291"),
        ("(if c {\nlet t = enemy()\nt.hit\n} else { a.hit }).grow()", "E0295"),
        ("when if c {\nlet t = enemy()\nt\n} else { a } {\nelse {}\n}", "E0320"),
    ])
    func `a place that its position refuses reports only that`(statement: String, code: String) {
        #expect(errors(of: statement).map { $0.prefix(12) } == ["error[\(code)]"])
    }

    // The `ref let` refers to the place that its own value's name does.
    @Test(arguments: [
        "ref let r = if c {\nref let q = &a.hits[0]\n&q.damage\n} else { &a.hits[1].damage }",
        "ref let r = when &s {\n.struck(h) { &h.damage }\n.idle { &a.hit.damage }\n}",
    ])
    func `a 'ref let' can take the place that a branch's own name refers to, where it outlives the branch`(
        statement: String,
    ) {
        #expect(errors(of: "\(statement)\nprint(r)") == [])
    }

    @Test func `a 'ref let' of a name for a part of a branch's own local says to copy it`() {
        let value = "if c {\nlet t = enemy()\nref let q = &t.hit\n&q\n} else { &a.hit }"
        #expect(errors(of: "ref let r = \(value)\nshow(&r)") == [
            "error[E0279]: 'q' ends with its block before 'r' does; declare 'let' and write 'copy q'",
        ])
    }
}

/// The error that says that the place a block lends as `place` ends with the block.
private func ended(_ place: String) -> String {
    "error[E0329]: '\(place)' ends with its block before its value is used; hold the value in a local declared outside "
        + "the block"
}
