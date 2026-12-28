import RayoDiagnostics
import Testing

/// Types that the tests' bodies use, one with a `deinit`, beside functions that take values of them.
private let declarations = """
    struct Torch(let id: Int) { deinit { print(id) } }
    struct Pouch(var count: Int, var slots: [2 of Int], var torch: Torch) {
        func total() -> Int { count }
        mutating func add() { count += 1 }
        consuming func spill() {}
        deinit { DEINIT }
    }
    func bump(_ n: mutable &Int) { n += 1 }
    func refill(_ pouch: mutable &Pouch) { pouch.count += 1 }
    func take(_ torch: Torch) { consume torch }
    func main() {}
    """

/// What checking a `deinit` of a struct `Pouch` whose body is `body` reports.
private func messages(inDeinit body: String) -> [String] {
    diagnostics(declarations.replacing("DEINIT", with: body)).map { "\($0.code.identifier): \($0.code.message)" }
}

struct `The body of a 'deinit'` {
    @Test(arguments: [
        "print(count)\nprint(self.count)",
        "print(total())\nprint(self.total())",
        "print(slots[0])",
        "var held = consume torch\nprint(held.id)\nheld = Torch(id: 2)\nprint(held.id)",
        "take(consume torch)",
        "consume torch",
        "if count > 0 { return }\nprint(count)",
        "",
    ])
    func `reads 'self', calls its plain methods, moves its fields out and returns early`(body: String) {
        #expect(messages(inDeinit: body).isEmpty)
    }

    @Test(arguments: [
        ("count = 1", "E0452: 'count' can't change in a 'deinit'; move it into a 'var' first"),
        ("self.count += 1", "E0452: 'count' can't change in a 'deinit'; move it into a 'var' first"),
        ("slots[0] = 1", "E0452: 'slots' can't change in a 'deinit'; move it into a 'var' first"),
        ("bump(mutable count)", "E0452: 'count' can't change in a 'deinit'; move it into a 'var' first"),
        ("self = Pouch(count: 1, slots: [1, 2], torch: Torch(id: 1))",
         "E0451: 'self' can't change in a 'deinit', which is already destroying it"),
        ("refill(mutable self)", "E0451: 'self' can't change in a 'deinit', which is already destroying it"),
        ("add()", "E0451: 'self' can't change in a 'deinit', which is already destroying it"),
        ("self.add()", "E0451: 'self' can't change in a 'deinit', which is already destroying it"),
        ("when mutable self { else {} }", "E0451: 'self' can't change in a 'deinit', which is already destroying it"),
        ("for s in mutable slots { s = 1 }", "E0452: 'slots' can't change in a 'deinit'; move it into a 'var' first"),
        ("ref var n = mutable count\nn = 1", "E0452: 'count' can't change in a 'deinit'; move it into a 'var' first"),
        ("torch.id = 1", "E0252: 'id' is a 'let' field, so it can't change"),
    ])
    func `can't change 'self' or a field of it`(body: String, message: String) {
        #expect(messages(inDeinit: body) == [message])
    }

    @Test(arguments: ["return 1", "if count > 0 { return count }"])
    func `returns no value`(body: String) {
        #expect(messages(inDeinit: body) == ["E0213: expected Void, found Int"])
    }

    @Test func `is checked whether or not 'main' reaches the type`() {
        #expect(messages(inDeinit: "print(lost)") == ["E0206: 'lost' isn't declared"])
    }
}

struct `The declaration of a 'deinit'` {
    @Test func `is an error the second time in one type, and points to the first`() throws {
        let source = "struct S {\n    deinit {}\n    deinit { lost() }\n    func f() { gone() }\n}\nfunc main() {}"
        let reported = diagnostics(source)
        #expect(reported.map(\.description) == [
            "3:5: error[E0448]: 'S' declares more than one 'deinit'",
            "3:14: error[E0206]: 'lost' isn't declared",
            "4:16: error[E0206]: 'gone' isn't declared",
        ])
        #expect(reported.first?.notes.map(\.description) == ["2:5: note: first declared here"])
    }

    @Test func `is an error outside a type's body, and the code after it is still checked`() {
        #expect(diagnostics("deinit { print(1) }\nfunc main() { lost() }").map(\.description) == [
            "1:1: error[E0447]: a 'deinit' belongs in a type's body, "
                + "since it says what destroying a value of the type does",
            "2:15: error[E0206]: 'lost' isn't declared",
        ])
    }

    @Test func `makes an enum move-only, one whose cases hold nothing included`() {
        let source = """
            enum Door {
                case open, shut
                deinit { print(1) }
            }
            func f(_ d: &Door) { _ = copy d }
            func g(_ d: Door) -> Door { d }
            func main() {}
            """
        #expect(diagnostics(source).map(\.description) == [
            "5:26: error[E0438]: can't copy a Door, since it declares a 'deinit'",
            "6:29: error[E0297]: the function returns a Door; write 'consume d'",
        ])
    }

    @Test func `is an error the second time in an enum too`() {
        let source = "enum E {\n    case a\n    deinit {}\n    deinit {}\n}\nfunc main() {}"
        let reported = diagnostics(source)
        #expect(reported.map(\.description) == ["4:5: error[E0448]: 'E' declares more than one 'deinit'"])
        #expect(reported.first?.notes.map(\.description) == ["3:5: note: first declared here"])
    }

    @Test func `keeps its type move-only where it fails to parse`() {
        let source = "struct S {\n    deinit\n}\nfunc f(_ s: &S) { _ = copy s }\nfunc main() {}"
        let cause = MoveOnlyCause(path: PartPath(), type: "S", reason: .declaresDeinit)
        #expect(errors(source) == [.missingBlock(found: .newline), .copyOfMoveOnly(type: "S", cause: cause)])
    }
}

struct `A 'deinit' that the source names` {
    @Test(arguments: [
        ("_ torch: Torch", "torch.deinit()", "'consume torch'"),
        ("_ pouch: Pouch", "pouch.deinit()", "'consume pouch'"),
        ("_ torch: Torch", "Torch(id: 1).deinit()", "'_ = Torch(id: 1)'"),
        ("_ torch: Torch", "torch.deinit(1)", "'consume torch'"),
    ])
    func `is an error that says how to destroy the value`(parameter: String, statement: String, drop: String) {
        let source = "\(declarations.replacing("DEINIT", with: ""))\nfunc f(\(parameter)) { \(statement) }"
        #expect(diagnostics(source).map(\.code.message) == [
            "a 'deinit' is never called by name; write \(drop) to destroy the value",
        ])
    }

    @Test(arguments: [
        ("_ torch: &Torch", "torch.deinit()"),
        ("_ torches: [2 of Torch]", "torches[0].deinit()"),
        ("_ pouch: Pouch", "pouch.torch.deinit()"),
        ("_ torch: &Torch", "Torch.deinit(torch)"),
        ("_ torch: &Torch", "print(torch.deinit)"),
    ])
    func `names no remedy where nothing there can destroy the value`(parameter: String, statement: String) {
        let source = "\(declarations.replacing("DEINIT", with: ""))\nfunc f(\(parameter)) { \(statement) }"
        #expect(diagnostics(source).map(\.code) == [.namedDeinit])
    }

    @Test func `is no member of a type that declares none`() {
        #expect(errors("struct S(let a: Int)\nfunc f(_ s: S) { s.deinit() }\nfunc main() {}") == [
            .noSuchMember(type: "S", name: "deinit"),
        ])
    }
}

/// Types whose values hold others, one with a `deinit` around it, beside functions that make and take their values.
private let rooms = """
    struct Torch(var id: Int) {
        deinit { print(id) }
        consuming func drop() {}
    }
    struct Name(let first: Int, let last: Int)
    enum Look { case near(Int), far }
    enum Lamp { case lit(Torch), numbered(Int), named(Name), looking(Look), dark }
    struct House(var lamp: Lamp, var torches: [2 of Torch]) { deinit { print(1) } }
    struct Street(var house: House)
    func makeHouse() -> House { House(lamp: .dark, torches: [Torch(id: 1), Torch(id: 2)]) }
    func makeStreet() -> Street { Street(house: makeHouse()) }
    func makeLamps() -> [2 of Lamp] { [.dark, .dark] }
    struct Barn(var racks: [2 of [2 of Torch]]) { deinit { print(2) } }
    func makeBarn() -> Barn { Barn(racks: makeRacks()) }
    func makeRacks() -> [2 of [2 of Torch]] { [[Torch(id: 1), Torch(id: 2)], [Torch(id: 3), Torch(id: 4)]] }
    func take(_ torch: Torch) { consume torch }
    func use(_ name: Name) { print(name.first) }
    func change(_ torch: mutable &Torch) { torch.id = 1 }
    func main() {}
    """

/// What checking a function whose body is `body`, and that returns what `result` writes, reports.
private func messages(inFunction body: String, returning result: String = "") -> [String] {
    diagnostics("func f() \(result) {\n\(body)\n}\n\(rooms)").map { "\($0.code.identifier): \($0.code.message)" }
}

struct `A part of a temporary that a 'when' or a 'for' inspects` {
    @Test(arguments: [
        "when makeHouse().lamp { .lit(t) { print(t.id) } .numbered(n) { print(n) } else {} }",
        "when makeHouse().lamp { .named(n) { use(copy n) } else {} }",
        "when makeStreet().house.lamp { .lit(t) { print(t.id) } else {} }",
        "for t in makeHouse().torches { print(t.id) }",
        "when makeLamps()[0] { .lit(t) { print(t.id) } else {} }",
        "when unsafe { makeHouse().lamp } { .lit(t) { print(t.id) } else {} }",
    ])
    func `may lie in a value that keeps it`(body: String) {
        #expect(messages(inFunction: body) == [])
    }

    @Test(arguments: [
        ("when makeHouse().lamp { .lit(t) { take(consume t) } else {} }", "t"),
        ("when makeHouse().lamp { .lit(t) { take(t) } else {} }", "t"),
        ("when makeHouse().lamp { .lit(t) { t.drop() } else {} }", "t"),
        ("when unsafe { makeHouse().lamp } { .lit(t) { take(consume t) } else {} }", "t"),
        ("for t in makeHouse().torches { take(consume t) }", "t"),
    ])
    func `gives up nothing where a 'deinit' needs the whole value`(body: String, part: String) {
        #expect(messages(inFunction: body) == [
            "E0334: can't move '\(part)' out, since the 'deinit' of 'House' needs the whole value",
        ])
    }

    @Test(arguments: [
        (".named(n) { use(n) } else {}", "", "E0292"),
        (".named(n) { let other = n } else {}", "", "E0277"),
        (".named(n) {\nvar other = Name(first: 1, last: 2)\nuse(copy other)\nother = n\n} else {}", "", "E0278"),
        (".named(n) { return n } else { return Name(first: 1, last: 2) }", "-> Name", "E0297"),
        (".looking(l) { when l { .near(n) { print(n) } .far {} } } else {}", "", "E0322"),
    ])
    func `written bare gives only the error that names the mark it needs`(
        arms: String,
        result: String,
        code: String,
    ) {
        let found = messages(inFunction: "when makeHouse().lamp { \(arms) }", returning: result)
        #expect(found.map { $0.prefix(5) } == ["\(code)"])
    }

    @Test func `is copied instead, where its type is copyable`() {
        #expect(messages(inFunction: "when makeHouse().lamp { .numbered(n) { print(consume n) } else {} }") == [
            "E0334: can't move 'n' out, since the 'deinit' of 'House' needs the whole value; "
                + "write 'copy' before it to take a copy",
        ])
    }

    @Test(arguments: ["t.id = 1", "t.id += 1", "change(mutable t)", "t = Torch(id: 2)"])
    func `can't be changed through its name`(change: String) {
        #expect(messages(inFunction: "when makeHouse().lamp { .lit(t) { \(change) } else {} }") == [
            "E0453: 't' can't change, since it names a part of a value kept whole for the 'deinit' of 'House'",
        ])
    }

    @Test(arguments: [
        ("when makeLamps()[0] { .lit(t) { t.id = 1 } else {} }", "t", "makeLamps()"),
        ("when makeLamps()[0] { .lit(t) { change(mutable t) } else {} }", "t", "makeLamps()"),
        ("when makeLamps()[0] { .lit(t) { t = Torch(id: 2) } else {} }", "t", "makeLamps()"),
        ("when makeLamps()[0] { .numbered(n) { n += 1 } else {} }", "n", "makeLamps()"),
        ("for t in makeRacks()[0] { t.id = 1 }", "t", "makeRacks()"),
        // The array can't be stored without the value around it, whose 'deinit' needs it.
        ("for t in makeBarn().racks[0] { t.id = 1 }", "t", "makeBarn()"),
    ])
    func `can't be changed through its name where an array keeps it`(body: String, name: String, temporary: String) {
        #expect(messages(inFunction: body) == [
            "E0454: '\(name)' can't change, since it's part of '\(temporary)', which is dropped right after; "
                + "store that in a 'var'",
        ])
    }

    @Test(arguments: [
        ("when makeLamps()[0] { .lit(t) { take(consume t) } else {} }", "t", ""),
        ("when makeLamps()[0] { .lit(t) { t.drop() } else {} }", "t", ""),
        ("for t in makeRacks()[0] { take(t) }", "t", ""),
        ("when makeLamps()[0] { .lit(t) { print(consume t.id) } else {} }", "t.id",
         "; write 'copy' before it to take a copy"),
    ])
    func `gives up nothing where an array keeps it`(body: String, part: String, remedy: String) {
        #expect(messages(inFunction: body) == [
            "E0315: can't move '\(part)' out of an element of an array\(remedy)",
        ])
    }
}

/// Enums with a `deinit`, one inside another type, beside functions that make and take their values.
private let lamps = """
    struct Torch(var id: Int) {
        deinit { print(id) }
        consuming func drop() {}
    }
    enum Lamp {
        case lit(Torch), dark
        deinit { print(0) }
    }
    enum Hook { case hung(Lamp, Torch), numbered(Lamp, Int), bare }
    func take(_ torch: Torch) { consume torch }
    func change(_ torch: mutable &Torch) { torch.id = 1 }
    func main() {}
    """

/// What checking a function whose body is `body`, which is given a lamp `l` and a hook `h`, reports.
private func messages(matching body: String) -> [String] {
    diagnostics("func f(_ l: Lamp, _ h: Hook) {\n\(body)\n}\n\(lamps)").map {
        "\($0.code.identifier): \($0.code.message)"
    }
}

struct `The self of an enum's 'deinit'` {
    @Test(arguments: [
        ("when mutable self { .lit(t) { t.id = 1 } .dark {} }",
         "E0451: 'self' can't change in a 'deinit', which is already destroying it"),
        ("self = .dark", "E0451: 'self' can't change in a 'deinit', which is already destroying it"),
    ])
    func `can't change`(body: String, message: String) {
        let source = lamps.replacing("deinit { print(0) }", with: "deinit { \(body) }")
        #expect(diagnostics(source).map { "\($0.code.identifier): \($0.code.message)" } == [message])
    }

    @Test(arguments: [
        "when consume self { .lit(t) { take(consume t) } .dark {} }",
        "when consume self { .lit(t) {\nt.id += 1\nprint(t.id)\n} .dark {} }",
        "when &self { .lit(t) { print(t.id) } .dark {} }",
    ])
    func `gives its parts to the names of a match`(body: String) {
        #expect(errors(lamps.replacing("deinit { print(0) }", with: "deinit { \(body) }")) == [])
    }
}

struct `A name in a match that keeps its subject whole` {
    @Test(arguments: [
        ("when consume l { .lit(t) { take(consume t) } .dark {} }", "t", "Lamp"),
        ("when Lamp.lit(Torch(id: 1)) { .lit(t) { take(consume t) } .dark {} }", "t", "Lamp"),
        ("when consume l { .lit(t) { take(t) } .dark {} }", "t", "Lamp"),
        ("when consume l { .lit(t) { t.drop() } .dark {} }", "t", "Lamp"),
        // Any type on the way to any part that the arm names keeps the whole subject.
        ("when consume h { .hung(.lit(t), other) {\nprint(t.id)\ntake(consume other)\n} else {} }", "other", "Lamp"),
    ])
    func `can't be consumed, and the error names the type with the 'deinit'`(body: String, part: String, type: String) {
        #expect(messages(matching: body).first
            == "E0334: can't move '\(part)' out, since the 'deinit' of '\(type)' needs the whole value")
    }

    @Test(arguments: [
        ("when consume h { .numbered(.lit(t), n) { print(t.id + consume n) } else {} }", "n"),
        ("when consume l { .lit(t) { print(consume t.id) } .dark {} }", "t.id"),
    ])
    func `is copied instead, where its type is copyable`(body: String, part: String) {
        #expect(messages(matching: body) == [
            "E0334: can't move '\(part)' out, since the 'deinit' of 'Lamp' needs the whole value; "
                + "write 'copy' before it to take a copy",
        ])
    }

    @Test(arguments: ["t.id = 1", "t.id += 1", "change(mutable t)", "t = Torch(id: 2)"])
    func `can't be changed`(change: String) {
        #expect(messages(matching: "when consume l { .lit(t) { \(change) } .dark {} }") == [
            "E0453: 't' can't change, since it names a part of a value kept whole for the 'deinit' of 'Lamp'",
        ])
    }

    @Test(arguments: [
        // Nothing on the way to `other` declares a `deinit`.
        "when consume h { .hung(_, other) { take(consume other) } else {} }",
        "when consume h { .hung(.lit(_), other) { take(consume other) } else {} }",
        "when consume h { .hung(m, _) { consume m } else {} }",
    ])
    func `is free where no type on the way to it declares one`(body: String) {
        #expect(messages(matching: body) == [])
    }
}
