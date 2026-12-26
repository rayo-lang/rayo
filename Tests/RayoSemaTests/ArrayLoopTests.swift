import RayoDiagnostics
import Testing

/// The struct whose arrays the loops go over, and functions that take one or an array of them.
private let declarations = """
    struct Enemy(var hp: Int, let armor: Int)
    struct World(var enemies: [3 of Enemy], let walls: [3 of Enemy], var waves: [2 of [3 of Enemy]])
    func makeEnemies() -> [3 of Enemy] { [Enemy(hp: 1, armor: 0), Enemy(hp: 2, armor: 0), Enemy(hp: 3, armor: 0)] }
    func heal(_ e: mutable &Enemy) { e.hp += 1 }
    func show(_ e: &Enemy) {}
    func take(_ e: Enemy) {}
    """

/// The errors in the body of a function with `parameters`, whose one statement is `loop`.
private func errors(ofLoop loop: String, taking parameters: String = "", after setup: String = "") -> [ErrorCode] {
    errors("func main() {}\nfunc f(\(parameters)) {\n\(setup)\n\(loop)\n}\n\(declarations)")
}

struct ArrayLoopTests {
    @Test(arguments: ["&enemies", "mutable enemies", "consume enemies", "copy enemies", "makeEnemies()"])
    func `a loop's name stands for an element, whatever the subject's mark`(subject: String) {
        let setup = "var enemies = makeEnemies()\nheal(mutable enemies[0])"
        #expect(errors(ofLoop: "for e in \(subject) where e.hp > 0 { show(&e) }", after: setup) == [])
        #expect(errors(ofLoop: "for _ in \(subject) {}", after: setup) == [])
    }

    @Test func `a loop over a literal takes its elements at the type they settle to`() {
        #expect(errors(ofLoop: "for n in [3, 1, 2] { g(&n) }\n}\nfunc g(_ n: &Int) {") == [])
        let mixed = "for n in [3, small] { g(&n) }\n}\nfunc g(_ n: &Int8) {"
        #expect(errors(ofLoop: mixed, after: "let small: Int8 = 1") == [])
    }

    @Test(arguments: [
        ("e: [3 of Enemy]", "e", PlaceMarks("e", mayMove: true, mayLend: true, mayLendForChange: true)),
        ("e: &[3 of Enemy]", "e", PlaceMarks("e", mayMove: false, mayLend: true)),
        ("e: mutable &[3 of Enemy]", "e", PlaceMarks("e", mayMove: false, mayLend: true, mayLendForChange: true)),
        ("w: World", "w.enemies", PlaceMarks("w.enemies", mayMove: true, mayLend: true, mayLendForChange: true)),
        ("w: World", "w.walls", PlaceMarks("w.walls", mayMove: true, mayLend: true)),
        ("w: World", "w.waves[1]", PlaceMarks("w.waves[1]", mayMove: false, mayLend: true, mayLendForChange: true)),
    ])
    func `a bare array is reported with the marks that its place allows`(
        parameter: String,
        subject: String,
        marks: PlaceMarks,
    ) {
        let found = errors(ofLoop: "for x in \(subject) { show(&x) }", taking: "_ \(parameter)")
        #expect(found == [.bareArraySubject(marks: marks)])
    }

    @Test func `the error for a bare array says what to write as the subject`() {
        let marks = PlaceMarks("a", mayMove: true, mayLend: true, mayLendForChange: true)
        let message = ErrorCode.bareArraySubject(marks: marks).message
        #expect(message == ErrorCode.bareEnumSubject(marks: marks).message.replacing("'when'", with: "'for'"))
    }

    @Test func `each branch of a subject needs its own mark`() {
        let found = errors(
            ofLoop: "for x in if flag { e } else { makeEnemies() } { show(&x) }",
            taking: "_ e: &[3 of Enemy], _ flag: Bool",
        )
        #expect(found == [.bareArraySubject(marks: PlaceMarks("e", mayMove: false, mayLend: false))])
    }

    @Test(arguments: [("&", ErrorCode.unsupportedReference), ("mutable ", .unsupportedMutableReference)])
    func `a branch of a subject lends no place`(mark: String, expected: ErrorCode) {
        let found = errors(
            ofLoop: "for x in if flag { \(mark)e } else { \(mark)e } { show(&x) }",
            taking: "_ e: mutable &[3 of Enemy], _ flag: Bool",
        )
        #expect(found == [expected, expected])
    }

    @Test(arguments: [("&", ErrorCode.unsupportedReference), ("mutable ", .unsupportedMutableReference)])
    func `a branch of the subject of a 'when' lends no place either`(mark: String, expected: ErrorCode) {
        let source = """
            func main() {}
            func f(_ s: mutable &Slot, _ flag: Bool) {
                when if flag { \(mark)s } else { \(mark)s } { .full {} .empty {} }
            }
            enum Slot { case full, empty }
            """
        #expect(errors(source) == [expected, expected])
    }

    @Test(arguments: [
        ("let e = makeEnemies()", "", ErrorCode.mutableOfLet(name: "e")),
        ("", "_ e: &[3 of Enemy]", .changeOfBorrowedParameter(name: "e", type: "[3 of Enemy]")),
        ("let a = makeEnemies()\nref let e = &a", "", .mutableOfReferenceLet(name: "e")),
    ])
    func `'mutable' of a subject that can't change is reported`(setup: String, parameter: String, expected: ErrorCode) {
        #expect(errors(ofLoop: "for x in mutable e { heal(mutable x) }", taking: parameter, after: setup) == [expected])
    }

    @Test func `'mutable' of a temporary is reported`() {
        let found = errors(ofLoop: "for x in mutable makeEnemies() { heal(mutable x) }")
        #expect(found == [.assignToTemporary(temporary: "makeEnemies()")])
    }

    @Test(arguments: ["e.hp = 0", "e.hp -= 1", "e = Enemy(hp: 1, armor: 0)", "heal(mutable e)"])
    func `a change through a name that a '&' lends says to write 'mutable'`(change: String) {
        let expected = ErrorCode.changeThroughSharedSubject(name: "e", place: "enemies")
        let setup = "var enemies = makeEnemies()\nheal(mutable enemies[0])"
        #expect(errors(ofLoop: "for e in &enemies { \(change) }", after: setup) == [expected])
        #expect(expected.message.contains("'mutable enemies'"))
    }

    @Test(arguments: ["x.hp = 0", "x.hp -= 1", "x = Enemy(hp: 1, armor: 0)", "heal(mutable x)"])
    func `a change through a name that a '&' lends doesn't say to write 'mutable' where that can't be`(change: String) {
        let expected = ErrorCode.changeOfSharedPart(name: "x", place: "e")
        #expect(errors(ofLoop: "for x in &e { \(change) }", taking: "_ e: &[3 of Enemy]") == [expected])
        #expect(!expected.message.contains("mutable"))
    }

    @Test func `a name that a '&' lends of what another one lends is no 'let'`() {
        let nested = "for r in &grid { for n in &r { n = 1 } }"
        let setup = "var grid = [[1, 2], [3, 4]]\ngrid[0][0] = 5"
        #expect(errors(ofLoop: nested, after: setup) == [.changeOfSharedPart(name: "n", place: "r")])
        let ofTemporary = errors(ofLoop: "for x in &makeEnemies() { x.hp = 0 }")
        #expect(ofTemporary == [.changeOfSharedPart(name: "x", place: "makeEnemies()")])
    }

    @Test func `a change of an element's 'let' field is reported as that, whatever the mark`() {
        for subject in ["&e", "mutable e", "consume e"] {
            let found = errors(ofLoop: "for x in \(subject) { x.armor = 0 }", taking: "_ e: [3 of Enemy]")
            #expect(found == [.changeOfLetField(field: "armor")])
        }
    }

    @Test func `an element that the loop owns changes in place, and is never assigned as a whole`() {
        #expect(errors(ofLoop: "for x in consume e { x.hp = 0; take(consume x) }", taking: "_ e: [3 of Enemy]") == [])
        let assigned = errors(ofLoop: "for x in consume e { x = Enemy(hp: 1, armor: 0) }", taking: "_ e: [3 of Enemy]")
        #expect(assigned == [.reassignedPart(name: "x")])
    }

    @Test func `an element lent for change may be assigned as a whole`() {
        let loop = "for x in mutable e { x = Enemy(hp: 1, armor: 0) }"
        #expect(errors(ofLoop: loop, taking: "_ e: mutable &[3 of Enemy]") == [])
    }

    @Test(arguments: ["&w.enemies", "mutable w.enemies", "&w.waves[1]", "mutable w.waves[1]", "consume w.enemies"])
    func `a loop goes over a field and over an element`(subject: String) {
        #expect(errors(ofLoop: "for x in \(subject) { show(&x) }", taking: "_ w: World") == [])
    }

    @Test func `a subject that names no type of its own is reported once`() {
        #expect(errors(ofLoop: "for x in [] { show(&x) }") == [.emptyArrayLiteral])
        #expect(errors(ofLoop: "for x in missing { show(&x) }") == [.notDeclared(name: "missing")])
    }
}
