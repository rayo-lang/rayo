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
