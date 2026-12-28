import Testing

/// Types with a `deinit`, one inside another, beside functions that make and take their values.
private let declarations = """
    struct Torch(let id: Int) { deinit { show(id) } }
    struct Hero(let id: Int, var torch: Torch) { deinit { show(id) } }
    struct Team(var hero: Hero)
    func take(_ torch: Torch) { consume torch }
    func makeHero() -> Hero { Hero(id: 1, torch: Torch(id: 2)) }
    """

/// The errors of a program whose `main` calls `f`, the function that `function` declares.
private func messages(in function: String, called call: String = "f(makeHero())") throws -> [String] {
    try errors(in: "\(function)\nfunc main() { \(call) }\n\(declarations)").map { line in
        String(line.drop { $0 != " " }.dropFirst())
    }
}

/// The errors of a program that destroys a `Lamp`, an enum of one case with a payload and one without, whose `deinit`
/// has the body `body`.
private func messages(inLampDeinit body: String) throws -> [String] {
    let type = "enum Lamp {\ncase lit(Torch), dark\ndeinit {\n\(body)\n}\n}"
    return try messages(in: type, called: "_ = Lamp.lit(Torch(id: 1))")
}

struct `A part of a value whose type declares a 'deinit'` {
    @Test(arguments: [
        ("func f(_ hero: Hero) { take(consume hero.torch) }", "hero.torch"),
        ("func f(_ hero: Hero) { let team = Team(hero: consume hero)\ntake(consume team.hero.torch) }",
         "team.hero.torch"),
        ("func f(_ hero: Hero) { consume hero\ntake(makeHero().torch) }", "torch"),
    ])
    func `can't be moved out, and the error names the type and its 'deinit'`(function: String, part: String) throws {
        #expect(try messages(in: function) == [
            "error[E0334]: can't move '\(part)' out, since the 'deinit' of 'Hero' needs the whole value",
        ])
    }

    @Test func `can't be moved out in a consuming method of the type either`() throws {
        let type = "struct Moth(var torch: Torch) {\nconsuming func burn() { take(consume torch) }\ndeinit {}\n}"
        #expect(try messages(in: type, called: "Moth(torch: Torch(id: 1)).burn()") == [
            "error[E0334]: can't move 'self.torch' out, since the 'deinit' of 'Moth' needs the whole value",
        ])
    }

    @Test func `can be copied where its type is copyable, as the error says`() throws {
        #expect(try messages(in: "func f(_ hero: Hero) { let id = consume hero.id\nshow(id) }") == [
            "error[E0334]: can't move 'hero.id' out, since the 'deinit' of 'Hero' needs the whole value; "
                + "write 'copy' before it to take a copy",
        ])
    }

    @Test(arguments: [
        "makeMoth().hit",
        "(if c { moth } else { makeMoth() }).hit",
        "if c { makeMoth().hit } else { copy moth.hit }",
        "unsafe { let n = 1; show(n); makeMoth().hit }",
    ])
    func `is copied from a value that has a name first, where a call or a branch gives the value`(
        part: String,
    ) throws {
        let moth = """
            struct Moth(var hit: Hit) { deinit { show(hit.damage) } }
            func makeMoth() -> Moth { Moth(hit: Hit(damage: 1)) }
            """
        let function = "func f(_ moth: &Moth, _ c: Bool) {\nif c { show(moth.hit.damage) }\n"
            + "let hit = \(part)\nshow(hit.damage)\n}"
        #expect(try messages(in: "\(function)\n\(moth)", called: "let m = makeMoth()\nf(&m, true)") == [
            "error[E0334]: can't move 'hit' out, since the 'deinit' of 'Moth' needs the whole value; "
                + "give the value it lies in a name first, and copy it from there",
        ])
    }

    @Test func `can't leave a block that reads it, where only one path makes the value`() throws {
        let source = """
            func f(_ moth: &Moth, _ c: Bool) {
                let n = (if c { (if c { moth } else { makeMoth() }).hit } else { moth.hit }).damage
                show(n)
            }
            struct Moth(var hit: Hit) { deinit { show(hit.damage) } }
            func makeMoth() -> Moth { Moth(hit: Hit(damage: 1)) }
            """
        #expect(try messages(in: source, called: "let m = makeMoth()\nf(&m, true)") == [
            "error[E0334]: can't move 'hit' out, since the 'deinit' of 'Moth' needs the whole value; "
                + "give the value it lies in a name first, and copy it from there",
        ])
    }

    @Test func `moves out in the type's own 'deinit', and not from a value inside it with another`() throws {
        // The field's own value moves out whole.
        let own = "struct Moth(var torch: Torch) { deinit { take(consume torch) } }"
        #expect(try messages(in: own, called: "let m = Moth(torch: Torch(id: 1))\nshow(m.torch.id)") == [])

        // A part of the field stays with the field's `deinit`.
        let inner = "struct Moth(var hero: Hero) { deinit { take(consume hero.torch) } }"
        #expect(try messages(in: inner, called: "let m = Moth(hero: makeHero())\nshow(m.hero.id)") == [
            "error[E0334]: can't move 'self.hero.torch' out, since the 'deinit' of 'Hero' needs the whole value",
        ])
    }
}

struct `The 'self' of a 'deinit'` {
    @Test(arguments: ["consume self", "burn()", "let other = consume self\nshow(other.torch.id)"])
    func `can't move whole, since the 'deinit' is destroying it already`(body: String) throws {
        let type = "struct Moth(var torch: Torch) {\nconsuming func burn() {}\ndeinit { \(body) }\n}"
        #expect(try messages(in: type, called: "let m = Moth(torch: Torch(id: 1))\nshow(m.torch.id)") == [
            "error[E0335]: can't move 'self' in its own 'deinit', which is already destroying it",
        ])
    }

    @Test(arguments: [
        ("if true { consume self } else { consume self }", 2),
        ("(unsafe { let n = 1; show(n); consume self })", 1),
    ])
    func `can't move whole into a match either, where a branch or a block with statements gives it`(
        subject: String,
        moves: Int,
    ) throws {
        let match = "when \(subject) { .lit(t) { show(t.id) } .dark {} }"
        let type = "enum Lamp {\ncase lit(Torch), dark\ndeinit { \(match) }\n}"
        #expect(try messages(in: type, called: "_ = Lamp.lit(Torch(id: 1))") == Array(
            repeating: "error[E0335]: can't move 'self' in its own 'deinit', which is already destroying it",
            count: moves,
        ))
    }

    @Test(arguments: [
        "if self == .dark {}",
        "if .dark == self {}",
        "if self != .dark {}",
        "when &self { .lit {} .dark {} }",
    ])
    func `can't be compared or matched on once a match may have taken its payload`(use: String) throws {
        #expect(try messages(inLampDeinit: "when consume self { .lit(t) { take(consume t) } .dark {} }\n\(use)") == [
            "error[E0310]: 'self.lit[0]' may have been moved out of 'self', so 'self' can't be used as a whole",
            "note: moved here",
        ])
    }

    @Test(arguments: [
        "if self == .dark {}",
        "when &self { .lit {} .dark {} }",
    ])
    func `can't be compared or matched on in the arm that takes its payload`(use: String) throws {
        #expect(try messages(inLampDeinit: "when consume self { .lit(t) { take(consume t)\n\(use) } .dark {} }") == [
            "error[E0309]: 'self.lit[0]' was moved out of 'self', so 'self' can't be used as a whole",
            "note: moved here",
        ])
    }

    @Test(arguments: [
        "if self == .dark {}\nwhen consume self { .lit(t) { take(consume t) } .dark {} }",
        "when consume self { .lit(t) { take(consume t) } .dark { if self == .dark {} } }",
        "when consume self { .lit(t) { take(consume t); return } .dark {} }\nif self == .dark {}",
    ])
    func `can be compared wherever its payload hasn't moved out`(body: String) throws {
        #expect(try messages(inLampDeinit: body) == [])
    }
}

struct `A part of a temporary that a 'when' or a 'for' inspects` {
    /// Types that keep their parts, one through its `deinit` and one as an array, beside functions that make them.
    private let rooms = """
        enum Lamp { case lit(Torch), dark }
        enum Look { case near(Int), far }
        struct House(var lamp: Lamp, var look: Look, var torches: [2 of Torch]) {
            deinit { for t in &torches { show(t.id) } }
        }
        func makeHouse() -> House { House(lamp: .dark, look: .far, torches: [Torch(id: 1), Torch(id: 2)]) }
        func makeLamps() -> [2 of Lamp] { [.dark, .dark] }
        struct Street(var house: House, var lamps: [2 of Lamp])
        func makeStreet() -> Street { Street(house: makeHouse(), lamps: makeLamps()) }
        """

    @Test(arguments: [
        "when makeHouse().lamp { .lit(t) { show(t.id) } .dark {} }",
        "when makeHouse().look { .near(n) { show(n) } .far {} }",
        "for t in makeHouse().torches { show(t.id) }",
        "when makeLamps()[0] { .lit(t) { show(t.id) } .dark {} }",
        // Each branch may make the value, or give a part of a temporary of its own.
        "when (if true { makeHouse() } else { makeHouse() }).lamp { .lit(t) { show(t.id) } .dark {} }",
        "when (if true { makeLamps() } else { makeLamps() })[0] { .lit(t) { show(t.id) } .dark {} }",
        "when (if true { makeStreet().house } else { makeHouse() }).lamp { .lit(t) { show(t.id) } .dark {} }",
        "for t in (if true { makeStreet().house } else { makeStreet().house }).torches { show(t.id) }",
        "when (unsafe { makeStreet().lamps })[0] { .lit(t) { show(t.id) } .dark {} }",
        "when (unsafe { (if true { makeStreet() } else { makeStreet() }).lamps })[0] { .lit {} .dark {} }",
    ])
    func `stays in the value that keeps it, so nothing moves out`(body: String) throws {
        #expect(try messages(in: "func f(_ hero: Hero) {\nconsume hero\n\(body)\n}\n\(rooms)") == [])
    }

    @Test(arguments: [
        ("when (if c { a } else { b }).lamp { .lit(t) { show(t.id) } .dark {} }",
         "E0334]: can't move 'lamp' out, since the 'deinit' of 'House' needs the whole value"),
        ("for t in (if c { a } else { b }).torches { show(t.id) }",
         "E0334]: can't move 'torches' out, since the 'deinit' of 'House' needs the whole value"),
        ("when (if c { l } else { l })[0] { .lit(t) { show(t.id) } .dark {} }",
         "E0315]: can't move an element out of an array"),
        // One branch that lends its place is enough, and an `unsafe` block lends one too.
        ("when (if c { a } else { makeHouse() }).lamp { .lit(t) { show(t.id) } .dark {} }",
         "E0334]: can't move 'lamp' out, since the 'deinit' of 'House' needs the whole value"),
        ("when (unsafe { l })[0] { .lit(t) { show(t.id) } .dark {} }",
         "E0315]: can't move an element out of an array"),
        ("when (if c { makeStreet().lamps } else { l })[0] { .lit(t) { show(t.id) } .dark {} }",
         "E0315]: can't move an element out of an array"),
        ("for t in (if c { (unsafe { a }) } else { makeStreet().house }).torches { show(t.id) }",
         "E0334]: can't move 'torches' out, since the 'deinit' of 'House' needs the whole value"),
        // So does an arm of a match, and the place that a pointer leads to is one that something else keeps.
        ("when (when &a.look { .near { makeHouse() } .far { a } }).lamp { .lit(t) { show(t.id) } .dark {} }",
         "E0334]: can't move 'lamp' out, since the 'deinit' of 'House' needs the whole value"),
        ("when (unsafe { p.pointee }).lamp { .lit(t) { show(t.id) } .dark {} }",
         "E0334]: can't move 'lamp' out, since the 'deinit' of 'House' needs the whole value"),
    ])
    func `can't be named in a place that a branch only lends`(body: String, error: String) throws {
        let function = """
            func f(_ c: Bool, _ a: &House, _ b: &House, _ l: &[2 of Lamp], _ p: *House) {
                show(a.torches[0].id)
                show(b.torches[0].id)
                when &l[0] { .lit(t) { show(t.id) } .dark {} }
                if c && unsafe p == p {}
                \(body)
            }
            """
        let call = "let h = makeHouse()\nlet l = makeLamps()\nf(true, h, h, l, unsafe ptr(to: h))"
        #expect(try messages(in: "\(function)\n\(rooms)", called: call) == ["error[\(error)"])
    }
}

struct `A value that a 'deinit' may read` {
    @Test(arguments: [
        // The type's own `deinit` runs as the method ends, or where it drops `self`.
        ("consuming func f() { isOpen = false }", "deinit { show(isOpen) }"),
        ("consuming func f() {\nisOpen = false\nconsume self\n}", "deinit { show(isOpen) }"),
        // A `deinit` that doesn't read the field may be changed to.
        ("consuming func f() { isOpen = false }", "deinit {}"),
    ])
    func `counts as read in a field, on the way to the end of 'self'`(method: String, cleanup: String) throws {
        let source = """
            struct Door(var isOpen: Bool) {
                \(method)
                \(cleanup)
            }
            func show(_ b: Bool) { _ = b }
            func main() { Door(isOpen: true).f() }
            """
        #expect(try errors(in: source) == [])
    }

    @Test func `counts as read in a field of a field, where any type around it declares the 'deinit'`() throws {
        let source = """
            struct Lock(var isOpen: Bool)
            struct Door(var lock: Lock) { deinit {} }
            struct House(var door: Door)
            func f(_ house: House) {
                var h = consume house
                show(h.door.lock.isOpen)
                h.door.lock.isOpen = false
            }
            func show(_ b: Bool) { _ = b }
            func main() { f(House(door: Door(lock: Lock(isOpen: true)))) }
            """
        #expect(try errors(in: source) == [])
    }

    @Test(arguments: [
        // Only a type around the place has a `deinit` that could read it.
        ("var p = makePair()\nshow(p.count)\nshow(p.torch.id)\np.count = 2", "p.count"),
        ("var p = makePair()\nshow(p.count)\nshow(p.torch.id)\np.torch = Torch(id: 3)", "p.torch"),
        // A destruction reads no whole value of a local.
        ("let t = Torch(id: 1)", "t"),
        ("let h = makeHero()", "h"),
        ("var t = Torch(id: 1)\nshow(t.id)\nt = Torch(id: 2)", "t"),
        // A value that another replaces is destroyed unread.
        ("var t = Torch(id: 1)\nt = Torch(id: 2)\nshow(t.id)", "t"),
        // So is one in a field, where the `deinit` finds the later value.
        ("var p = Post(id: 1)\nshow(p.id)\np.id = 3\np.id = 4", "p.id"),
        // The `deinit` of a value around a part doesn't run as another value takes the part's place.
        ("var h = makeHero()\nshow(h.torch.id)\nh.torch = Torch(id: 2)\nh.torch = Torch(id: 3)", "h.torch"),
        ("var h = House(pair: makePair())\nshow(h.pair.count)\nh.pair.count = 2\nh.pair = makePair()", "h.pair.count"),
    ])
    func `is never read where no 'deinit' around it runs before another value takes its place`(
        body: String,
        place: String,
    ) throws {
        let source = """
            func f() {
                \(body)
            }
            struct Pair(var torch: Torch, var count: Int)
            func makePair() -> Pair { Pair(torch: Torch(id: 1), count: 1) }
            struct Post(var id: Int) { deinit { show(id) } }
            struct House(var pair: Pair) { deinit { show(pair.count) } }
            """
        #expect(try messages(in: source, called: "f()")
            == ["error[E0308]: the value assigned to '\(place)' is never read"])
    }

    @Test func `is never read in a part of a borrowed value, before another value takes the part's place`() throws {
        let source = """
            func f(_ h: mutable &Hero) {
                show(h.torch.id)
                h.torch = Torch(id: 2)
                h.torch = Torch(id: 3)
            }
            """
        #expect(try messages(in: source, called: "var h = makeHero()\nf(mutable h)")
            == ["error[E0308]: the value assigned to 'h.torch' is never read"])
    }

    @Test func `leaves a second value for a 'let' the error it is, though it would destroy the first`() throws {
        let source = """
            func f() {
                let t = Torch(id: 1)
                show(t.id)
                t = Torch(id: 2)
                show(t.id)
            }
            """
        #expect(try messages(in: source, called: "f()") == [
            "error[E0306]: 't' is a 'let', so it can't be assigned again",
        ])
    }
}
