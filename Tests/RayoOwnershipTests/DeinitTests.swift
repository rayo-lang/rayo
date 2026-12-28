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

    @Test func `can be copied where its type is copyable, as the error says`() throws {
        #expect(try messages(in: "func f(_ hero: Hero) { let id = consume hero.id\nshow(id) }") == [
            "error[E0334]: can't move 'hero.id' out, since the 'deinit' of 'Hero' needs the whole value; "
                + "write 'copy' before it to take a copy",
        ])
    }

    @Test(arguments: ["makeMoth().hit", "(if c { moth } else { makeMoth() }).hit"])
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
        """

    @Test(arguments: [
        "when makeHouse().lamp { .lit(t) { show(t.id) } .dark {} }",
        "when makeHouse().look { .near(n) { show(n) } .far {} }",
        "for t in makeHouse().torches { show(t.id) }",
        "when makeLamps()[0] { .lit(t) { show(t.id) } .dark {} }",
    ])
    func `stays in the value that keeps it, so nothing moves out`(body: String) throws {
        #expect(try messages(in: "func f(_ hero: Hero) {\nconsume hero\n\(body)\n}\n\(rooms)") == [])
    }
}

struct `A value that a 'deinit' may read` {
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
