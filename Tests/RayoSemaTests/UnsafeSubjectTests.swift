import RayoDiagnostics
import Testing

/// The struct and the enum that the subjects hold, and functions that take the struct.
private let declarations = """
    struct Enemy(var hp: Int)
    enum State { case idle, struck(Enemy) }
    func heal(_ e: mutable &Enemy) { e.hp += 1 }
    func show(_ e: &Enemy) {}
    """

/// The errors in the body of a function given two pointers and a borrowed array, whose one statement is `statement`.
private func errors(of statement: String) -> [ErrorCode] {
    let parameters = "_ p: *[2 of Enemy], _ q: *State, _ a: &[2 of Enemy]"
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
    ])
    func `a bare place inside 'unsafe' is reported with the marks that it allows`(subject: String, marks: PlaceMarks) {
        #expect(errors(of: "for e in \(subject) { show(&e) }") == [.bareArraySubject(marks: marks)])
    }

    @Test func `a bare enum inside 'unsafe' is reported with the marks that a match allows`() {
        let marks = PlaceMarks("q.pointee", mayMove: false, mayLend: true, mayLendForChange: true)
        let match = "when unsafe q.pointee { .struck(e) { show(&e) } .idle {} }"
        #expect(errors(of: match) == [.bareEnumSubject(marks: marks)])
    }

    @Test(arguments: ["unsafe {\nlet t = copy a\nt\n}", "unsafe {\nlet t = copy a\nunsafe { t }\n}"])
    func `a bare local that ends with its block is reported with no mark that would lend it`(subject: String) {
        let marks = PlaceMarks("t", mayMove: true, mayLend: false)
        #expect(errors(of: "for e in \(subject) { show(&e) }") == [.bareArraySubject(marks: marks)])
    }
}
