import Testing
import RayoDiagnostics

/// The declarations the tests' bodies use: a struct with a nested struct and an array in it.
private let declarations = """
    struct Enemy(var stats: Stats, var slots: [2 of Int])
    struct Stats(var hp: Int)
    func makeEnemy() -> Enemy { Enemy(stats: Stats(hp: 1), slots: [1, 2]) }
    """

/// The locals the tests' bodies start from.
private let locals = """
    var a = 1
        var b = 2
        var e = makeEnemy()
        var g: [2 of [2 of Int]] = [[1, 2], [3, 4]]
        var i: UInt = 1
        var c = true
    """

/// The errors that `statement`, after `locals` in `main`'s body, reports, each as its column, code and message. The
/// statement is the line after the locals, so the line number says nothing more.
private func messages(of statement: String) -> [String] {
    errorLines(inMain: "\(locals)\n    \(statement)", beside: declarations).map { line in
        String(line.drop { $0 != ":" }.dropFirst())
    }
}

struct BorrowedPlaceTests {
    // A `let` or `var` owns its value, and the place's value has an owner already, so the declaration writes how it
    // takes the value, or says that it refers to the place.
    @Test(arguments: [
        ("var x = e", "var", "e", "'consume e' or 'copy e'"),
        ("var x = e.stats", "var", "e.stats", "'consume e.stats' or 'copy e.stats'"),
        ("let x = e.slots", "let", "e.slots", "'consume e.slots' or 'copy e.slots'"),
        ("let x = g[i]", "let", "g[i]", "'copy g[i]'"),
        ("var x = g[i + 1]", "var", "g[i + 1]", "'copy g[i + 1]'"),
        ("var x = g[i /* next */ +\n 1]", "var", "g[i + 1]", "'copy g[i + 1]'"),
    ])
    func `a 'let' or 'var' given a place names the place, and says to write the marks that fit it, or '&'`(
        statement: String,
        keyword: String,
        place: String,
        marks: String,
    ) {
        #expect(messages(of: statement) == [
            "13: error[E0277]: a '\(keyword)' can't borrow '\(place)'; "
                + "write \(marks), or '&\(place)' and declare 'ref let'",
        ])
    }

    // A name that refers to another owner's value can't be moved from, so `consume` before it would be an error too.
    @Test(arguments: [
        "ref let r = &e\nlet x = r",
        "for r in &row { let x = r }",
        "for r in mutable row { let x = r }",
        "when &v { .one(r) { let x = r } .none {} }",
        "when mutable v { .one(r) { let x = r } .none {} }",
    ])
    func `a 'let' given a name that refers to a place says to write 'copy' or '&', and not 'consume'`(body: String) {
        let source = """
            func main() {}
            func f(_ e: &Enemy, _ row: mutable &[2 of Enemy], _ v: mutable &Slot) {
            \(body)
            }
            enum Slot { case one(Enemy), none }
            \(declarations)
            """
        let marks = PlaceMarks("r", mayMove: false, mayLend: false)
        #expect(errors(source) == [.ownerBorrowsPlace(keyword: "let", marks: marks)])
    }

    @Test func `a 'let' given a borrowed parameter says to write 'copy' or '&', and not 'consume'`() {
        let reported = diagnostics("func main() {}\nfunc f(_ p: &Enemy) {\n    let x = p\n}\n\(declarations)")
        #expect(reported.map(\.description) == [
            "3:13: error[E0277]: a 'let' can't borrow 'p'; write 'copy p', or '&p' and declare 'ref let'",
        ])
    }

    @Test func `a 'let' given an element that a loop owns may also take it with 'consume'`() {
        let function = "func f(_ row: [2 of Enemy]) { for r in consume row { let x = r } }"
        let marks = PlaceMarks("r", mayMove: true, mayLend: false)
        #expect(errors("func main() {}\n\(function)\n\(declarations)") == [
            .ownerBorrowsPlace(keyword: "let", marks: marks),
        ])
    }

    // A `let` or `var` that holds a reference would hold it as a value, which rayoc doesn't build.
    @Test(arguments: [
        ("let x = &a", "let", [13]), ("var x = &e.stats", "var", [13]), ("let x: Int = &a", "let", [18]),
        ("var x = if c { &a } else { &b }", "var", [20, 32]),
    ])
    func `a 'let' or 'var' given '&' of a place is reported as unsupported`(
        statement: String, keyword: String, columns: [Int],
    ) {
        #expect(messages(of: statement) == columns.map {
            "\($0): error[E0288]: a '\(keyword)' holding a reference isn't supported; declare 'ref let', or remove "
                + "the '&'"
        })
    }

    // An assignment that borrowed its place would leave its target naming a value it doesn't own. `consume` fits only
    // a place the code may move the value out of, which an element isn't.
    @Test(arguments: [
        ("g[0] = e.slots", 12, "e.slots", "'consume e.slots' or 'copy e.slots'"),
        ("g[0] = g[1]", 12, "g[1]", "'copy g[1]'"), ("e.slots = g[0]", 15, "g[0]", "'copy g[0]'"),
    ])
    func `an assignment of a place names the place, and says to write the marks that fit it`(
        statement: String, column: Int, place: String, marks: String,
    ) {
        #expect(messages(of: statement) == [
            "\(column): error[E0278]: an assignment can't borrow '\(place)'; write \(marks)",
        ])
    }

    // The value of an assignment is checked even where its target can't be assigned, so its mistakes are reported.
    @Test func `an assignment to a target that fails still reports the place its value gives`() {
        #expect(messages(of: "nope = e") == [
            "5: error[E0206]: 'nope' isn't declared",
            "12: error[E0278]: an assignment can't borrow 'e'; write 'consume e' or 'copy e'",
        ])
    }

    // `_ =` takes its value as any assignment does, so nothing written says whether it drops the place's value or a
    // copy of it.
    @Test(arguments: [
        ("_ = e", "e", "'consume e' or 'copy e'"), ("_ = e.stats", "e.stats", "'consume e.stats' or 'copy e.stats'"),
        ("_ = g", "g", "'consume g' or 'copy g'"), ("_ = g[i]", "g[i]", "'copy g[i]'"),
        ("ref let r = &e\n    _ = r", "r", "'copy r'"),
    ])
    func `a place dropped with '_ =' names the place, and says to write the marks that fit it`(
        statement: String, place: String, marks: String,
    ) {
        #expect(messages(of: statement) == ["9: error[E0278]: an assignment can't borrow '\(place)'; write \(marks)"])
    }

    // A borrowing parameter's value is its caller's, so the function can't move it out.
    @Test func `a borrowing parameter dropped with '_ =' says to write 'copy' alone`() {
        let reported = diagnostics("func main() {}\nfunc f(_ p: &Enemy) {\n    _ = p\n}\n\(declarations)")
        #expect(reported.map(\.description) == ["3:9: error[E0278]: an assignment can't borrow 'p'; write 'copy p'"])
    }

    // An `if` hands its position to the branch that runs, so each branch that ends in a place is reported there.
    @Test func `each branch of an 'if' that gives a 'let', a 'var' or an assignment a place is reported`() {
        #expect(messages(of: "var x = if c { g[0] } else if !c { g[1] } else { copy g[0] }").map { $0.prefix(16) } == [
            "20: error[E0277]", "40: error[E0277]",
        ])
        #expect(messages(of: "let x = if c { makeEnemy() } else { e }").map { $0.prefix(16) } == ["41: error[E0277]"])
        #expect(messages(of: "e = if c { makeEnemy() } else { e }").map { $0.prefix(16) } == ["37: error[E0278]"])
    }

    // A value that no place holds is owned by what receives it, and so is a place in a temporary, which dies with its
    // statement. A compound assignment reads its value, as its operator's operand.
    @Test(arguments: [
        "var x = copy a", "let x = consume a", "var x = a + 1", "let x = makeEnemy().stats.hp", "var x = e.slots.count",
        "var x = if c { copy a } else { 1 }", "b = copy a", "b = consume a", "b = makeEnemy().stats.hp", "b += a",
        "e.stats = consume e.stats", "_ = consume e", "_ = copy e.slots", "_ = copy g[i]", "_ = makeEnemy().stats",
    ])
    func `a value, a copy, a consume or a place in a temporary needs nothing written`(statement: String) {
        #expect(messages(of: statement) == [])
    }

    // A `ref let` takes a reference to the place it refers to, on each branch of an `if`.
    @Test(arguments: [
        "ref let x = &a", "ref let x = &e.stats", "ref let x = &g[i][0]", "ref let x = &e.slots[1]",
        "ref let x: Int = &a", "ref let x = if c { &g[0] } else { &g[1] }",
        "ref let x = if c { &e.stats.hp } else { &b }\n    print(x)",
    ])
    func `a 'ref let' takes '&' of a local, or of a field or an element of one`(statement: String) {
        #expect(messages(of: statement) == [])
    }

    // A place written bare is a value the `ref let` would copy or move, so the error names the reference to write.
    // The `ref let` still refers to the place, so the error leaves the body's meaning whole.
    @Test(arguments: [
        ("ref let x = a", 17, "a"), ("ref let x = e.stats", 17, "e.stats"), ("ref let x = g[i]", 17, "g[i]"),
        ("ref let x: Int = e.stats.hp", 22, "e.stats.hp"), ("ref let x = if c { &g[0] } else { g[1] }", 39, "g[1]"),
    ])
    func `a 'ref let' given a place without '&' names the place with '&'`(
        statement: String, column: Int, place: String,
    ) {
        #expect(messages(of: statement) == [
            "\(column): error[E0287]: a 'ref let' takes a reference; write '&\(place)'",
        ])
    }

    // A `mutable` lends its place for change, which only a `ref var` takes, and rayoc builds no `ref var`.
    @Test(arguments: [("ref let x = mutable a", 17), ("ref let x = if c { &a } else { mutable b }", 36)])
    func `a 'ref let' given 'mutable' reports the 'mutable' as unsupported`(statement: String, column: Int) {
        #expect(messages(of: statement) == [
            "\(column): error[E0289]: \(ErrorCode.unsupportedMutableReference.message)",
        ])
    }

    // Each branch of an `if` stands in the `ref let`'s position, so branches of two types are reported as an `if`'s.
    @Test func `a 'ref let' of an 'if' whose branches refer to places of two types reports the branches' types`() {
        #expect(messages(of: "ref let x = if c { &a } else { &c }") == [
            "36: error[E0254]: the 'if' gives Int in one branch and Bool in another",
        ])
    }

    // A `let`, a `var` or an assignment given a place of an implicitly copyable type takes a copy of its value.
    @Test(arguments: [
        "var x = a", "let x = e.stats.hp", "let x = g[i][0]", "var x = i", "let x = c", "b = a",
        "e.stats.hp = g[0][1]", "var x = if c { a } else { b }", "_ = a", "_ = i", "_ = c", "_ = e.stats.hp",
    ])
    func `a 'let', a 'var' or an assignment given an Int, a UInt or a Bool place needs nothing written`(
        statement: String,
    ) {
        #expect(messages(of: statement) == [])
    }

    // `&` of an array's count, or of a call's result or a part of it, lends a temporary that holds the value, which
    // Only a built-in is lent a temporary, and only one written bare.
    @Test(arguments: [
        ("ref let x = &e.slots.count", 17), ("ref let x = if c { &i } else { &e.slots.count }", 36),
        ("ref let x = &makeEnemy()", 17), ("ref let x = &makeEnemy().stats.hp", 17),
    ])
    func `a 'ref let' given '&' of a value that no local holds reports the lending as unsupported`(
        statement: String, column: Int,
    ) {
        #expect(messages(of: statement) == [
            "\(column): error[E0286]: lending a value that no local holds isn't supported; put it in a 'let' and "
                + "lend that",
        ])
    }

    // A `ref let` refers to a place, so a value that no place holds, a place in a temporary among them, gives it
    // nothing to refer to. Each branch of an `if` stands in the `ref let`'s position, so each that gives a value is
    // reported, even beside one that gives a place.
    @Test(arguments: [
        ("ref let x = 1", [17]), ("ref let x = copy a", [17]), ("ref let x = makeEnemy().stats", [17]),
        ("ref let x = a + b", [17]), ("ref let x = if c { &e.stats.hp } else { 1 }", [45]),
        ("ref let x = if c { copy a } else { 1 }", [24, 40]),
    ])
    func `a 'ref let' given a value says to declare 'let' or 'var'`(statement: String, columns: [Int]) {
        #expect(messages(of: statement) == columns.map {
            "\($0): error[E0280]: a 'ref let' refers to a place, not a value; declare 'let' or 'var' to own the value"
        })
    }

    // A local that a branch declares ends with the branch, while a `ref let` outside it lives on, so the `ref let`
    // can't refer to it, whether the branch ends in the local or in a part of it.
    @Test(arguments: [
        ("ref let x = if c {\n        let t = a + 1\n        &t\n    } else { &b }\n    print(x)", "x", "t"),
        (
            "ref let s = if c {\n        let f = makeEnemy()\n        &f.stats\n    } else { &e.stats }\n"
                + "    print(s.hp)",
            "s", "f.stats",
        ),
    ])
    func `a 'ref let' of a place in a local that ends with its branch says to declare 'let'`(
        statement: String, binding: String, place: String,
    ) {
        #expect(messages(of: statement) == [
            "10: error[E0279]: '\(place)' ends with its block before '\(binding)' does; declare 'let' and write "
                + "'consume \(place)' or 'copy \(place)'",
        ])
    }

    @Test(arguments: ["ref var x = a", "ref var x = &a", "ref var x = mutable a", "ref var x = mutable g[i][0]"])
    func `a 'ref var' is reported as unsupported, whatever its place is written as`(statement: String) {
        #expect(messages(of: "\(statement)\n    print(x)") == ["13: error[E0281]: 'ref var' isn't supported"])
    }

    // `mutable` of a `&` is wrong wherever it stands, and a declaration whose value fails reports nothing more.
    @Test func `a 'ref var' given 'mutable &a' reports the 'mutable', naming 'mutable a'`() {
        #expect(messages(of: "ref var x = mutable &a\n    print(x)") == [
            "17: error[E0290]: 'mutable' takes a place, not a reference; write 'mutable a'",
        ])
    }

    @Test func `a 'var' of '_' is reported for its name alone, whatever its value`() {
        #expect(messages(of: "var _ = a").map { $0.prefix(16) } == ["9: error[E0218]:"])
    }

    // A binding of `_` declares no local, so nothing takes its value, and a place it is given needs no mark.
    @Test(arguments: [("var _ = e", 9), ("let _ = e.stats", 9), ("ref let _ = e", 13), ("let _ = &e", 9)])
    func `a declaration of '_' given a struct's place is reported for its name alone`(statement: String, column: Int) {
        #expect(messages(of: statement).map { $0.prefix { $0 != "'" } } == ["\(column): error[E0218]: "])
    }
}
