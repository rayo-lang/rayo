import Testing

/// Types that have something to destroy, beside functions that make, take and read their values.
private let declarations = """
    struct Torch(let id: Int) { deinit { use(id) } }
    struct Pair(var a: Torch, var b: Torch)
    struct Trio(var pair: Pair, var c: Torch)
    enum Slot { case full(Torch, Torch), empty }
    func torch(_ id: Int) -> Torch { Torch(id: id) }
    func pair() -> Pair { Pair(a: torch(1), b: torch(2)) }
    func trio() -> Trio { Trio(pair: pair(), c: torch(3)) }
    func slot() -> Slot { .full(torch(1), torch(2)) }
    func take(_ t: Torch) { use(t.id) }
    func take(_ p: Pair) { use(p.a.id) }
    func take(_ t: Torch, _ n: Int) { use(t.id + n) }
    func use(_ n: Int) { _ = n }
    func again() -> Bool { true }
    """

/// The destructions, and what decides their flags, that the ownership stage leaves in the function
/// `f(_ c: Bool, _ t: Torch, _ p: Pair)` whose body is `body`, as the IR's text writes them.
private func destructions(_ body: String) throws -> [String] {
    let source = """
        func f(_ c: Bool, _ t: Torch, _ p: Pair) {
            \(body)
            use(if c { 1 } else { 2 })
        }
        func main() { f(true, torch(1), pair()) }
        \(declarations)
        """
    return try ended("f(_: Bool, _: Torch, _: Pair)", in: source).split(separator: "\n")
        .filter { $0.contains("destroy") }.map { String($0.trimmingPrefix("  ")) }
}

struct `What a destruction destroys` {
    @Test(arguments: [
        // A place that holds its value on every path is destroyed whole.
        ("use(t.id + p.a.id)", ["destroy %2", "destroy %1"]),
        // One that was moved on every path isn't destroyed, and nor is a parameter that it took with it.
        ("take(consume t)\nuse(p.a.id)", ["destroy %2"]),
        ("if c { take(consume t) } else { consume t }\nuse(p.a.id)", ["destroy %3", "destroy %2"]),
        // What is left of a value that gave up a part goes a part at a time, unless the part is given another value.
        ("take(consume p.a)\nuse(t.id)", ["destroy %2.1", "destroy %1"]),
        ("take(consume p.a)\ntake(consume p.b)\ntake(consume t)", []),
        ("var q = consume p\ntake(consume q.a)\nq.a = consume t\nuse(q.a.id)", ["destroy %3"]),
        // A place that holds a value on some paths has a flag, and so does a part that has one apart from the rest.
        ("if c { take(consume t) }\nuse(p.a.id)", ["destroy %2", "destroy %1 if %4"]),
        ("if c { take(consume p.a) }\ntake(consume t)", ["destroy %2.1", "destroy %2.0 if %4"]),
        ("if c { take(consume p) } else { take(consume p.a) }\ntake(consume t)", ["destroy %2.1 if %4"]),
        // Both branches of a call's argument give up a value, and each keeps the other's.
        ("take(if c { consume t } else { consume p.a })", ["destroy %2.1", "destroy %2.0 if %5", "destroy %1 if %6"]),
    ])
    func `is what every path leaves in the place`(body: String, expected: [String]) throws {
        let found = try destructions(body)
        #expect(found == expected)
    }

    @Test(arguments: [
        // The old value goes where the place holds one, and has a flag of its own where only some paths left it.
        ("var u = consume t\nuse(u.id)\nu = torch(2)\ntake(consume u)\ntake(consume p)", ["destroy %5"]),
        ("var u = consume t\ntake(consume u)\nu = torch(2)\ntake(consume u)\ntake(consume p)", []),
        ("var u = consume t\nif c { take(consume u) }\nu = torch(2)\ntake(consume u)\ntake(consume p)",
         ["destroy %5 if %7"]),
        // A part's old value is all that goes, or, for a value that gave up a part, what is left.
        ("var q = consume p\nq.a = consume t\ntake(consume q)", ["destroy %5"]),
        ("var q = consume p\ntake(consume q.a)\nq = pair()\ntake(consume q)\ntake(consume t)", ["destroy %5.1"]),
        // An array's element always holds one.
        ("var all = [consume t, torch(2)]\nlet i: UInt = 1\nall[i] = torch(3)\nuse(all[0].id)\nconsume p",
         ["destroy %9", "destroy %10", "destroy %3"]),
    ])
    func `is the old value of an assigned place, wherever it holds one`(body: String, expected: [String]) throws {
        let found = try destructions(body)
        #expect(found == expected)
    }

    @Test(arguments: [
        ("mutable &Torch", "u = torch(3)", "mutable p.a", ["displace %0 into %2", "destroy %2"]),
        ("mutable &Pair", "u.b = torch(3)", "mutable p", ["displace %0.1 into %2", "destroy %2"]),
        ("*Torch", "unsafe { u.pointee = torch(3) }", "ptr(to: mutable p.a)",
         ["displace *%1 into %3", "destroy %3"]),
    ])
    func `is the old value of a place that the function doesn't own, which always holds one`(
        type: String,
        assignment: String,
        argument: String,
        expected: [String],
    ) throws {
        let source = """
            func f(_ u: \(type)) { \(assignment) }
            func main() {
                var p = pair()
                unsafe { f(\(argument)) }
            }
            """
        let lines = try ended("f(_: \(type))", in: "\(source)\n\(declarations)").split(separator: "\n")
        let found = lines.filter { $0.contains(/destroy|displace/) }.map { String($0.trimmingPrefix("  ")) }
        #expect(found == expected)
    }

    @Test(arguments: [
        // A part at any depth leaves the parts around it.
        ("let q = Trio(pair: consume p, c: consume t)\nif c { take(consume q.pair.a) }",
         ["destroy %3.1", "destroy %3.0.1", "destroy %3.0.0 if %5"]),
        // A place that a loop's passes move and fill again holds a value on the way out only where the last one did.
        ("var u = consume t\nwhile c {\ntake(consume u)\nif again() { break }\nu = torch(1)\n}\nconsume p",
         ["destroy %7", "destroy %3 if %9"]),
        // An arm of a match on a value it owns destroys the parts that it gives no name before its body.
        ("take(consume t)\nwhen slot() {\n.full(a, _) { use(a.id) }\n.empty {}\n}\nconsume p",
         ["destroy %7", "destroy %3.full[1]", "destroy %4", "destroy %3"]),
    ])
    func `is what the paths through parts, loops and matches leave`(body: String, expected: [String]) throws {
        let found = try destructions(body)
        #expect(found == expected)
    }

    @Test func `is nothing in code that no path reaches`() throws {
        let found = try destructions("use(t.id + p.a.id)\nif c { return }\nreturn\nlet u = torch(3)\nuse(u.id)")
        #expect(found == ["destroy %2", "destroy %1", "destroy %2", "destroy %1"])
    }
}

/// The destructions that the ownership stage leaves in the `deinit` of an enum whose body is `body`, as the IR's text
/// writes them. The enum holds one torch, a slot beside a torch, or nothing.
private func destructions(inEnumDeinit body: String) throws -> [String] {
    let source = """
        enum Net {
            case one(Torch), tied(Slot, Torch), loose
            deinit {
                \(body)
            }
        }
        func main() { _ = Net.loose }
        \(declarations)
        """
    return try ended("Net.deinit", in: source).split(separator: "\n")
        .filter { $0.contains("destroy") }.map { String($0.trimmingPrefix("  ")) }
}

struct `What the end of an enum's 'deinit' destroys` {
    @Test func `is the payload of the case that a test finds there, where no part moved out`() throws {
        let found = try destructions(inEnumDeinit: "use(1)")
        #expect(found == [
            "destroy %0.one[0] if %0 is .one",
            "destroy %0.tied[1] if %0 is .tied",
            "destroy %0.tied[0] if %0 is .tied",
        ])
    }

    @Test func `is what the parts taken on some paths leave, in the enums inside it too`() throws {
        let found = try destructions(inEnumDeinit: """
            when consume self {
                .tied(.full(a, _), _) { use(a.id) }
                else {}
            }
            """)
        // The arm's own block comes last in the text, and destroys the part it took.
        #expect(found == [
            "destroy %0.one[0] if %0 is .one",
            "destroy %0.tied[1] if %0 is .tied",
            "destroy %0.tied[0].full[1] if %0 is .tied and %0.tied[0] is .full",
            "destroy %0.tied[0].full[0] if %0 is .tied and %0.tied[0] is .full and %7",
            "destroy %2",
        ])
    }

    @Test func `asks for no case that every path to it has settled`() throws {
        let found = try destructions(inEnumDeinit: """
            when consume self {
                .tied(.full(a, _), _) {
                    use(a.id)
                    return
                }
                else {}
            }
            use(1)
            """)
        #expect(found == [
            "destroy %0.one[0] if %0 is .one",
            "destroy %0.tied[1] if %0 is .tied",
            "destroy %0.tied[0] if %0 is .tied",
            "destroy %2",
            "destroy %0.tied[1]",
            "destroy %0.tied[0].full[1]",
        ])
    }
}

/// The lines of the function `f` of `source`, as the ownership stage leaves it, that speak of the local `flag`.
private func lines(about flag: String, in source: String) throws -> [String] {
    let text = try ended("f(_: Bool, _: Torch, _: Torch)", in: "\(source)\n\(declarations)")
    return text.split(separator: "\n").map { String($0.trimmingPrefix("  ")) }.filter { line in
        line.split { " :,".contains($0) }.contains { $0 == flag }
    }
}

struct `What a destruction's flag says` {
    @Test func `is that a parameter holds its argument until a path moves it`() throws {
        let source = """
            func f(_ c: Bool, _ t: Torch, _ u: Torch) {
                if c { take(consume t) }
                consume u
            }
            func main() { f(true, torch(1), torch(2)) }
            """
        #expect(try lines(about: "%4", in: source) == [
            "temp %4: Bool", "declare %4", "%4 = operand true", "%4 = operand false", "destroy %1 if %4", "retire %4",
        ])
    }

    @Test func `is that a local holds a value from each store to each move`() throws {
        let source = """
            func f(_ c: Bool, _ t: Torch, _ u: Torch) {
                var v = consume t
                while c {
                    take(consume v)
                    if again() { break }
                    v = torch(1)
                }
                consume u
            }
            func main() { f(true, torch(1), torch(2)) }
            """
        #expect(try lines(about: "%8", in: source) == [
            "temp %8: Bool", "declare %8", "%8 = operand false", "%8 = operand true", "%8 = operand false",
            "destroy %3 if %8", "retire %8", "%8 = operand true",
        ])
    }

    @Test func `is what the place's own said, for the old value that an assignment takes out of it`() throws {
        let source = """
            func f(_ c: Bool, _ t: Torch, _ u: Torch) {
                var v = consume t
                if c { take(consume v) }
                v = consume u
                use(v.id)
            }
            func main() { f(true, torch(1), torch(2)) }
            """
        #expect(try lines(about: "%6", in: source) == [
            "temp %6: Bool", "declare %6", "%6 = operand false", "%6 = operand read %7", "destroy %5 if %6",
            "retire %6",
        ])
    }

    @Test func `is what a part's own said, for that part of an old value`() throws {
        let source = """
            func f(_ c: Bool, _ t: Torch, _ u: Torch) {
                var q = Pair(a: consume t, b: consume u)
                if c { take(consume q.a) }
                q = pair()
                use(q.a.id)
            }
            func main() { f(true, torch(1), torch(2)) }
            """
        #expect(try lines(about: "%6", in: source) == [
            "temp %6: Bool", "declare %6", "%6 = operand false", "%6 = operand read %7", "destroy %5.0 if %6",
            "retire %6",
        ])
        #expect(try lines(about: "%7", in: source) == [
            "temp %7: Bool", "declare %7", "%7 = operand false", "%7 = operand true", "%7 = operand false",
            "%6 = operand read %7", "%7 = operand true", "retire %7",
        ])
    }

    @Test func `is that no branch led a move to the place`() throws {
        let source = """
            func f(_ c: Bool, _ t: Torch, _ u: Torch) {
                take(if c { consume t } else { consume u })
            }
            func main() { f(true, torch(1), torch(2)) }
            """
        #expect(try lines(about: "%5", in: source) == [
            "temp %5: Bool", "declare %5", "%5 = operand true", "%5 = notEqual read %5, read %6", "destroy %1 if %5",
            "retire %5",
        ])
        #expect(try lines(about: "%6", in: source) == [
            "temp %6: Bool", "declare %6", "%6 = operand false", "%6 = operand true", "%5 = notEqual read %5, read %6",
            "retire %6",
        ])
    }
}
