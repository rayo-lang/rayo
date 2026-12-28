import Testing

/// What the statements below change, and `f`, which runs one of them with a pointer to a Pack, a borrowed one, a Bool,
/// and Packs of its own to name.
private let declarations = """
    struct Item(var n: Int) { mutating func grow() { n += 1 } }
    struct Pack(var n: Int, var item: Item)
    func make() -> Pack { Pack(n: 0, item: Item(n: 0)) }
    func bump(_ n: mutable &Int) -> Int { n += 1; return n }
    func see(_ p: &Pack) {}
    func main() {
        var pack = make()
        f(unsafe ptr(to: mutable pack), &pack, true)
    }
    """

/// The errors of `statement`, which `f` runs, each as its column, code and message.
private func messages(of statement: String) -> [String] {
    let source = """
        \(declarations)
        func f(_ p: *Pack, _ borrowed: &Pack, _ c: Bool) {
        var a = make()
        var b = make()
        let fixed = make()
        \(statement)
        if c { see(&a); see(&b); see(&fixed); see(&borrowed); print(unsafe p.pointee.n) }
        }
        """
    return diagnostics(source).map { String($0.description.trimmingPrefix(/\d+:/)) }
}

/// The error for a change at `column` of a place through `reader`, which says what to write instead.
private func refused(_ reader: String, at column: Int, saying remedy: String) -> [String] {
    ["\(column): error[E0455]: can't change a place through '\(reader)', which only reads it; \(remedy)"]
}

@Suite("Changing a place through 'unsafe' or a branch")
struct ReadPlaceChangeTests {
    @Test(arguments: [
        ("unsafe p.pointee.n = 1", "unsafe p.pointee.n"),
        ("unsafe p.pointee.n += 1", "unsafe p.pointee.n"),
        ("unsafe p.pointee = make()", "unsafe p.pointee"),
        ("(unsafe p.pointee).n = 1", "unsafe p.pointee"),
        ("(unsafe { p.pointee }).item.n = 1", "unsafe { p.pointee }"),
        // Statements that run first stay before the change.
        ("(unsafe { print(1); a }).n = 1", "unsafe { print(1); a }"),
    ])
    func `an assignment that needs 'unsafe' says to put the whole statement in a block`(
        statement: String,
        reader: String,
    ) {
        let remedy = "put the whole statement in 'unsafe { … }' instead"
        #expect(messages(of: statement) == refused(reader, at: 1, saying: remedy))
    }

    @Test(arguments: [
        ("print(bump(mutable unsafe p.pointee.n))", "unsafe p.pointee.n", 20),
        ("let grown = bump(mutable (unsafe p.pointee).n)\nprint(grown)", "unsafe p.pointee", 26),
        ("(unsafe p.pointee).item.grow()", "unsafe p.pointee", 1),
    ])
    func `a call that changes the place says to put the call or the statement in a block`(
        statement: String,
        reader: String,
        column: Int,
    ) {
        let remedy = "put the whole call or statement in 'unsafe { … }' instead"
        #expect(messages(of: statement) == refused(reader, at: column, saying: remedy))
    }

    @Test(arguments: [
        ("(unsafe a).n = 2", "unsafe a", 1),
        ("unsafe a.n = 2", "unsafe a.n", 1),
        ("unsafe a = make()", "unsafe a", 1),
        ("(unsafe { a }).n = 2", "unsafe { a }", 1),
        ("(unsafe (unsafe a)).n = 2", "unsafe (unsafe a)", 1),
        ("(unsafe a.item).grow()", "unsafe a.item", 1),
        ("print(bump(mutable (unsafe a).n))", "unsafe a", 20),
        // Code that is inside `unsafe` already needs no other.
        ("unsafe { (unsafe p.pointee).n = 1 }", "unsafe p.pointee", 10),
        ("_ = unsafe ptr(to: mutable (unsafe p.pointee).n)", "unsafe p.pointee", 28),
    ])
    func `a change that needs no 'unsafe' there says to leave it out`(statement: String, reader: String, column: Int) {
        #expect(messages(of: statement) == refused(reader, at: column, saying: "leave the 'unsafe' out"))
    }

    @Test(arguments: [
        ("(if c { a } else { b }).n = 2", "if c { a } else { b }", 1),
        ("(if c { a } else { make() }).n = 2", "if c { a } else { make() }", 1),
        ("(unsafe (if c { p.pointee } else { a })).n = 2", "unsafe (if c { p.pointee } else { a })", 1),
        ("print(bump(mutable (if c { a } else { b }).n))", "if c { a } else { b }", 20),
    ])
    func `a change through a branch says to make it in the branch`(
        statement: String,
        reader: String,
        column: Int,
    ) {
        #expect(messages(of: statement) == refused(reader, at: column, saying: "change it inside the branch instead"))
    }

    @Test(arguments: [
        ("(unsafe fixed).n = 2", "9: error[E0251]: "),
        ("(unsafe borrowed).n = 2", "9: error[E0230]: "),
    ])
    func `a place that couldn't change without the 'unsafe' either gets that error`(statement: String, error: String) {
        let reported = messages(of: statement)
        #expect(reported.count == 1)
        #expect(reported.first?.hasPrefix(error) == true)
    }

    @Test(arguments: [
        ("make().n = 1", "make()"),
        ("unsafe make().n = 1", "unsafe make().n"),
        ("(unsafe make()).n = 1", "unsafe make()"),
        ("(unsafe copy a).n = 1", "unsafe copy a"),
        ("(if c { make() } else { copy a }).n = 1", "if c { make() } else { copy a }"),
        // The block's own local ends with it.
        ("(unsafe { let t = make(); t }).n = 1", "unsafe { let t = make(); t }"),
    ])
    func `a change of a value that nothing else holds still says that it does nothing`(
        statement: String,
        temporary: String,
    ) {
        #expect(messages(of: statement) == [changedTemporary(temporary, at: "1")])
    }
}
