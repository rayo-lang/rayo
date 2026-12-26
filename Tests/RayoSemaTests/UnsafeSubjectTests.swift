import RayoDiagnostics
import Testing

/// The struct and the enum that the subjects hold, and functions that take the struct.
private let declarations = """
    struct Enemy(var hp: Int)
    enum State { case idle, struck(Enemy) }
    enum Row { case none, full([2 of Enemy]) }
    func heal(_ e: mutable &Enemy) { e.hp += 1 }
    func show(_ e: &Enemy) {}
    """

/// The errors in the body of a function whose one statement is `statement`, given two pointers, a Bool, and an array
/// and an enum that it borrows.
private func errors(of statement: String) -> [ErrorCode] {
    let parameters = "_ p: *[2 of Enemy], _ q: *State, _ c: Bool, _ a: &[2 of Enemy], _ w: &Row"
    return errors("func main() {}\nfunc f(\(parameters)) {\n\(statement)\n}\n\(declarations)")
}

@Suite("Subjects inside 'unsafe'")
struct UnsafeSubjectTests {
    @Test(arguments: [
        "for e in unsafe &p.pointee { show(&e) }",
        "for e in unsafe mutable p.pointee { heal(mutable e) }",
        "when unsafe &q.pointee { .struck(e) { show(&e) } .idle {} }",
        "when unsafe mutable q.pointee { .struck(e) { heal(mutable e) } .idle {} }",
    ])
    func `a loop and a match take the place that 'unsafe' lends`(statement: String) {
        #expect(errors(of: statement) == [])
    }

    @Test(arguments: ["&", "mutable "])
    func `a block that runs statements first lends a place that outlives it`(mark: String) {
        #expect(errors(of: "for e in unsafe {\nlet r = p\n\(mark)r.pointee\n} { show(&e) }") == [])
        #expect(errors(of: "when unsafe {\nlet r = q\n\(mark)r.pointee\n} { .struck(e) { show(&e) } .idle {} }") == [])
    }

    @Test(arguments: ["&", "mutable "])
    func `a block can't lend a subject its own local`(mark: String) {
        let expected = [ErrorCode.lentPastBlock(place: "t")]
        let array = "var t = [Enemy(hp: 1)]\nheal(mutable t[0])"
        #expect(errors(of: "for e in unsafe {\n\(array)\n\(mark)t\n} { show(&e) }") == expected)
        let state = "var t: State = .idle\nt = .struck(Enemy(hp: 1))"
        #expect(errors(of: "when unsafe {\n\(state)\n\(mark)t\n} { .struck(e) { show(&e) } .idle {} }") == expected)
    }

    @Test func `a change through a name that 'unsafe &' lends says to write 'mutable'`() {
        let expected = [ErrorCode.changeThroughSharedSubject(name: "e", place: "p.pointee")]
        #expect(errors(of: "for e in unsafe &p.pointee { e.hp = 0 }") == expected)
    }

    @Test(arguments: [
        ("unsafe p.pointee", PlaceMarks("p.pointee", mayMove: false, mayLend: true, mayLendForChange: true)),
        ("unsafe { a }", PlaceMarks("a", mayMove: false, mayLend: true)),
        ("unsafe { unsafe { a } }", PlaceMarks("a", mayMove: false, mayLend: true)),
        ("unsafe {\nref let r = &a\nr\n}", PlaceMarks("r", mayMove: false, mayLend: true)),
        ("unsafe {\nref let r = &p.pointee\nr\n}", PlaceMarks("r", mayMove: false, mayLend: true)),
        (
            "unsafe {\nref let r = if c { &a } else { &p.pointee }\nr\n}",
            PlaceMarks("r", mayMove: false, mayLend: true),
        ),
        (
            "unsafe {\nref let r = when &w { .full(x) { &x } .none { &a } }\nr\n}",
            PlaceMarks("r", mayMove: false, mayLend: true),
        ),
    ])
    func `a bare place inside 'unsafe' is reported with the marks that it allows`(subject: String, marks: PlaceMarks) {
        #expect(errors(of: "for e in \(subject) { show(&e) }") == [.bareArraySubject(marks: marks)])
    }

    @Test func `a bare enum inside 'unsafe' is reported with the marks that a match allows`() {
        let marks = PlaceMarks("q.pointee", mayMove: false, mayLend: true, mayLendForChange: true)
        let match = "when unsafe q.pointee { .struck(e) { show(&e) } .idle {} }"
        #expect(errors(of: match) == [.bareEnumSubject(marks: marks)])
    }

    @Test(arguments: [
        ("unsafe {\nlet t = copy a\nt\n}", "t", true),
        ("unsafe {\nlet t = copy a\nunsafe { t }\n}", "t", true),
        ("unsafe {\nlet t = copy a\nref let r = &t\nr\n}", "r", false),
        ("unsafe {\nlet t = copy a\nunsafe {\nref let r = &t\nr\n}\n}", "r", false),
        ("unsafe {\nlet t = copy a\nref let r = if c { &a } else { &t }\nr\n}", "r", false),
        ("unsafe {\nlet t = copy a\nref let r = unsafe {\nref let s = &t\n&s\n}\nr\n}", "r", false),
        ("unsafe {\nlet t = Row.full(copy a)\nref let r = when &t { .full(x) { &x } .none { &a } }\nr\n}", "r", false),
    ])
    func `a bare name for what ends with its block is reported with no mark that would lend it`(
        subject: String,
        name: String,
        mayMove: Bool,
    ) {
        let marks = PlaceMarks(name, mayMove: mayMove, mayLend: false)
        #expect(errors(of: "for e in \(subject) { show(&e) }") == [.bareArraySubject(marks: marks)])
    }

    @Test func `a bare enum that ends with its block is reported with no mark that would lend it`() {
        let match = "when unsafe {\nlet t = State.idle\nref let r = &t\nr\n} { .struck(e) { show(&e) } .idle {} }"
        let marks = PlaceMarks("r", mayMove: false, mayLend: false)
        #expect(errors(of: match) == [.bareEnumSubject(marks: marks)])
    }

    @Test func `a change through a name that a block lends of its own local doesn't say to write 'mutable'`() {
        let loop = "for e in unsafe {\nvar t = [Enemy(hp: 1)]\nheal(mutable t[0])\n&t\n} { e.hp = 0 }"
        #expect(errors(of: loop) == [.changeOfSharedPart(name: "e", place: "t")])
    }
}
