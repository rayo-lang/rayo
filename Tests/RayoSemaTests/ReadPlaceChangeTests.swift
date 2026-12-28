import Testing

/// What the statements below change, and `f`, which runs one of them with a pointer to a Pack, a pointer to an index,
/// a borrowed Pack, a Bool, and Packs of its own to name.
private let declarations = """
    struct Item(var n: Int) { mutating func grow() { n += 1 } }
    struct Pack(var n: Int, var item: Item, var xs: [2 of Int], var ys: [2 of Item])
    func make() -> Pack { Pack(n: 0, item: Item(n: 0), xs: [1, 2], ys: [Item(n: 1), Item(n: 2)]) }
    func bump(_ n: mutable &Int) -> Int { n += 1; return n }
    func see(_ p: &Pack) {}
    enum Mode { case on, off }
    extern(c) func pick() -> UInt
    func main() {
        var pack = make()
        var index: UInt = 0
        f(unsafe ptr(to: mutable pack), unsafe ptr(to: mutable index), &pack, true)
    }
    """

/// The errors of `statement`, which `f` runs, each as its column, code and message.
private func messages(of statement: String) -> [String] {
    let source = """
        \(declarations)
        func f(_ p: *Pack, _ q: *UInt, _ borrowed: &Pack, _ c: Bool) {
        var a = make()
        var b = make()
        let fixed = make()
        see(&a)
        \(statement)
        if c { see(&a); see(&b); see(&fixed); see(&borrowed); print(unsafe p.pointee.n); print(unsafe q.pointee) }
        }
        """
    return diagnostics(source).map { String($0.description.trimmingPrefix(/\d+:/)) }
}

/// A statement that changes a place through a reader, which only reads it, and the statement that does as its error
/// says.
private struct RefusedChange: CustomTestStringConvertible {
    let statement: String
    let reader: String
    let column: Int
    let applied: String

    init(_ statement: String, through reader: String, at column: Int = 1, becomes applied: String) {
        self.statement = statement
        self.reader = reader
        self.column = column
        self.applied = applied
    }

    var testDescription: String { statement }

    /// Expects the statement's one error to give `remedy`, and the statement that follows it to be accepted.
    func expect(remedy: String) {
        let reason = "can't change a place through '\(reader)', which only reads it"
        #expect(messages(of: statement) == ["\(column): error[E0455]: \(reason); \(remedy)"])
        #expect(messages(of: applied) == [], "following the advice: \(applied)")
    }
}

@Suite("Changing a place through 'unsafe' or a branch")
struct ReadPlaceChangeTests {
    @Test(arguments: [
        RefusedChange(
            "unsafe p.pointee.n = 1",
            through: "unsafe p.pointee.n",
            becomes: "unsafe { p.pointee.n = 1 }",
        ),
        RefusedChange(
            "unsafe p.pointee.n += 1",
            through: "unsafe p.pointee.n",
            becomes: "unsafe { p.pointee.n += 1 }",
        ),
        RefusedChange(
            "unsafe p.pointee = make()",
            through: "unsafe p.pointee",
            becomes: "unsafe { p.pointee = make() }",
        ),
        RefusedChange("(unsafe p.pointee).n = 1", through: "unsafe p.pointee", becomes: "unsafe { p.pointee.n = 1 }"),
        RefusedChange(
            "(unsafe { p.pointee }).item.n = 1",
            through: "unsafe { p.pointee }",
            becomes: "unsafe { p.pointee.item.n = 1 }",
        ),
        // An index needs the `unsafe`, though a local holds the array.
        RefusedChange(
            "unsafe a.xs[q.pointee] = 5",
            through: "unsafe a.xs[q.pointee]",
            becomes: "unsafe { a.xs[q.pointee] = 5 }",
        ),
        RefusedChange(
            "unsafe a.xs[q.pointee] += 5",
            through: "unsafe a.xs[q.pointee]",
            becomes: "unsafe { a.xs[q.pointee] += 5 }",
        ),
        RefusedChange(
            "(unsafe a.ys[q[0]]).n = 5",
            through: "unsafe a.ys[q[0]]",
            becomes: "unsafe { a.ys[q[0]].n = 5 }",
        ),
        RefusedChange(
            "unsafe a.xs[pick()] = 5",
            through: "unsafe a.xs[pick()]",
            becomes: "unsafe { a.xs[pick()] = 5 }",
        ),
        RefusedChange(
            "unsafe (unsafe a.xs[q.pointee]) = 5",
            through: "unsafe (unsafe a.xs[q.pointee])",
            becomes: "unsafe { a.xs[q.pointee] = 5 }",
        ),
    ])
    private func `an assignment that needs 'unsafe' says to put the whole statement in a block`(change: RefusedChange) {
        change.expect(remedy: "put the whole statement in 'unsafe { … }' instead")
    }

    @Test(arguments: [
        RefusedChange(
            "print(bump(mutable unsafe p.pointee.n))",
            through: "unsafe p.pointee.n",
            at: 20,
            becomes: "print(unsafe { bump(mutable p.pointee.n) })",
        ),
        RefusedChange(
            "let grown = bump(mutable (unsafe p.pointee).n)\nprint(grown)",
            through: "unsafe p.pointee",
            at: 26,
            becomes: "let grown = unsafe { bump(mutable p.pointee.n) }\nprint(grown)",
        ),
        RefusedChange(
            "(unsafe p.pointee).item.grow()",
            through: "unsafe p.pointee",
            becomes: "unsafe { p.pointee.item.grow() }",
        ),
        // An index needs the `unsafe`, though a local holds the array.
        RefusedChange(
            "print(bump(mutable unsafe a.xs[q.pointee]))",
            through: "unsafe a.xs[q.pointee]",
            at: 20,
            becomes: "print(unsafe { bump(mutable a.xs[q.pointee]) })",
        ),
        RefusedChange(
            "(unsafe a.ys[q.pointee]).grow()",
            through: "unsafe a.ys[q.pointee]",
            becomes: "unsafe { a.ys[q.pointee].grow() }",
        ),
    ])
    private func `a call that changes the place says to put the call or the statement in a block`(
        change: RefusedChange,
    ) {
        change.expect(remedy: "put the whole call or statement in 'unsafe { … }' instead")
    }

    @Test(arguments: [
        RefusedChange("(unsafe a).n = 2", through: "unsafe a", becomes: "a.n = 2"),
        RefusedChange("unsafe a.n = 2", through: "unsafe a.n", becomes: "a.n = 2"),
        RefusedChange("unsafe a = make()", through: "unsafe a", becomes: "a = make()"),
        RefusedChange("(unsafe { a }).n = 2", through: "unsafe { a }", becomes: "a.n = 2"),
        RefusedChange("(unsafe (unsafe a)).n = 2", through: "unsafe (unsafe a)", becomes: "a.n = 2"),
        RefusedChange("(unsafe a.item).grow()", through: "unsafe a.item", becomes: "a.item.grow()"),
        RefusedChange(
            "print(bump(mutable (unsafe a).n))",
            through: "unsafe a",
            at: 20,
            becomes: "print(bump(mutable a.n))",
        ),
        // An index that needs `unsafe` has one of its own.
        RefusedChange(
            "unsafe a.xs[unsafe q.pointee] = 5",
            through: "unsafe a.xs[unsafe q.pointee]",
            becomes: "a.xs[unsafe q.pointee] = 5",
        ),
        RefusedChange(
            "(unsafe a).xs[unsafe q.pointee] = 5",
            through: "unsafe a",
            becomes: "a.xs[unsafe q.pointee] = 5",
        ),
        // Code that is inside `unsafe` already needs no other.
        RefusedChange(
            "unsafe { (unsafe p.pointee).n = 1 }",
            through: "unsafe p.pointee",
            at: 10,
            becomes: "unsafe { p.pointee.n = 1 }",
        ),
        RefusedChange(
            "unsafe { unsafe a.xs[q.pointee] = 5 }",
            through: "unsafe a.xs[q.pointee]",
            at: 10,
            becomes: "unsafe { a.xs[q.pointee] = 5 }",
        ),
        RefusedChange(
            "_ = unsafe ptr(to: mutable (unsafe p.pointee).n)",
            through: "unsafe p.pointee",
            at: 28,
            becomes: "_ = unsafe ptr(to: mutable p.pointee.n)",
        ),
    ])
    private func `a change that needs no 'unsafe' there says to leave it out`(change: RefusedChange) {
        change.expect(remedy: "leave the 'unsafe' out")
    }

    @Test func `an index outside the 'unsafe' that needs one puts the whole statement in the block`() {
        // The index has an error of its own, which the block answers too.
        let remedy = "put the whole statement in 'unsafe { … }' instead"
        #expect(messages(of: "(unsafe a).xs[q.pointee] = 5") == [
            "1: error[E0455]: can't change a place through 'unsafe a', which only reads it; \(remedy)",
            "17: error[E0403]: 'pointee' needs 'unsafe'; write 'unsafe' before it, or put it in an 'unsafe' block",
        ])
        #expect(messages(of: "unsafe { a.xs[q.pointee] = 5 }") == [])
    }

    @Test func `an operation that needs 'unsafe' elsewhere says nothing of what the place needs`() {
        #expect(messages(of: "print(q.pointee); unsafe a.xs[0] = 5") == [
            "9: error[E0403]: 'pointee' needs 'unsafe'; write 'unsafe' before it, or put it in an 'unsafe' block",
            "19: error[E0455]: can't change a place through 'unsafe a.xs[0]', which only reads it; "
                + "leave the 'unsafe' out",
        ])
        #expect(messages(of: "print(unsafe q.pointee); a.xs[0] = 5") == [])
    }

    @Test(arguments: [
        RefusedChange(
            "(unsafe { print(1); a }).n = 1",
            through: "unsafe { print(1); a }",
            becomes: "unsafe { print(1); a.n = 1 }",
        ),
        RefusedChange(
            "(unsafe { print(1); a }).n += 1",
            through: "unsafe { print(1); a }",
            becomes: "unsafe { print(1); a.n += 1 }",
        ),
        RefusedChange(
            "(unsafe { print(1); p.pointee }).n = 1",
            through: "unsafe { print(1); p.pointee }",
            becomes: "unsafe { print(1); p.pointee.n = 1 }",
        ),
        RefusedChange(
            "(unsafe { print(1); a }).item.grow()",
            through: "unsafe { print(1); a }",
            becomes: "unsafe { print(1); a.item.grow() }",
        ),
        RefusedChange(
            "print(bump(mutable (unsafe { print(1); a }).n))",
            through: "unsafe { print(1); a }",
            at: 20,
            becomes: "print(unsafe { print(1); bump(mutable a.n) })",
        ),
        RefusedChange(
            "_ = unsafe ptr(to: mutable (unsafe { print(1); a }).n)",
            through: "unsafe { print(1); a }",
            at: 28,
            becomes: "_ = unsafe { print(1); ptr(to: mutable a.n) }",
        ),
        // The statement may be inside `unsafe` already, and an inner block may run the statements.
        RefusedChange(
            "unsafe { (unsafe { print(1); a }).n = 1 }",
            through: "unsafe { print(1); a }",
            at: 10,
            becomes: "unsafe { unsafe { print(1); a.n = 1 } }",
        ),
        RefusedChange(
            "(unsafe { unsafe { print(1); a } }).n = 1",
            through: "unsafe { unsafe { print(1); a } }",
            becomes: "unsafe { unsafe { print(1); a.n = 1 } }",
        ),
    ])
    private func `a change through a block that runs statements first says to make it in the block`(
        change: RefusedChange,
    ) {
        change.expect(remedy: "change it inside the block instead")
    }

    @Test(arguments: [
        RefusedChange(
            "(if c { a } else { b }).n = 2",
            through: "if c { a } else { b }",
            becomes: "if c { a.n = 2 } else { b.n = 2 }",
        ),
        RefusedChange(
            "(if c { a } else { make() }).n = 2",
            through: "if c { a } else { make() }",
            becomes: "if c { a.n = 2 }",
        ),
        RefusedChange(
            "(unsafe (if c { p.pointee } else { a })).n = 2",
            through: "unsafe (if c { p.pointee } else { a })",
            becomes: "unsafe { if c { p.pointee.n = 2 } else { a.n = 2 } }",
        ),
        RefusedChange(
            "print(bump(mutable (if c { a } else { b }).n))",
            through: "if c { a } else { b }",
            at: 20,
            becomes: "print(if c { bump(mutable a.n) } else { bump(mutable b.n) })",
        ),
        // A branch, or the block around it, may run statements first.
        RefusedChange(
            "(if c { print(1); a } else { b }).n = 2",
            through: "if c { print(1); a } else { b }",
            becomes: "if c { print(1); a.n = 2 } else { b.n = 2 }",
        ),
        RefusedChange(
            "(unsafe { print(1); if c { a } else { b } }).n = 2",
            through: "unsafe { print(1); if c { a } else { b } }",
            becomes: "unsafe { print(1); if c { a.n = 2 } else { b.n = 2 } }",
        ),
    ])
    private func `a change through a branch says to make it in the branch`(change: RefusedChange) {
        change.expect(remedy: "change it inside the branch instead")
    }

    @Test(arguments: [
        ("(unsafe fixed).n = 2", "9: error[E0251]: "),
        ("(unsafe borrowed).n = 2", "9: error[E0230]: "),
        ("(unsafe { print(1); fixed }).n = 2", "21: error[E0251]: "),
        // No branch could change it either.
        ("(if c { a } else { fixed }).n = 2", "20: error[E0251]: "),
        ("(if c { borrowed } else { a }).n = 2", "9: error[E0230]: "),
        ("(when Mode.on { .on { a } .off { fixed } }).n = 2", "34: error[E0251]: "),
    ])
    func `a place that couldn't change where it is named either gets that error`(statement: String, error: String) {
        let reported = messages(of: statement)
        #expect(reported.count == 1)
        #expect(reported.first?.hasPrefix(error) == true, "\(reported)")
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
