import Testing
import RayoDiagnostics

/// A struct that holds a struct, and a function that makes one.
private let enemyAndStats = """

    func made() -> Enemy { Enemy(stats: Stats(alive: true, hp: 100), armor: 5) }
    struct Enemy(var stats: Stats, var armor: Int)
    struct Stats(let alive: Bool, var hp: Int) { func look() {} }
    """

/// A program whose `f` holds the `let` `l` and the `var` `e`, takes the borrowed parameter `p`, and runs `body`.
private func source(running body: borrowing String) -> String {
    "func main() {}\nfunc f(_ p: &Enemy) {\nlet l = made()\nvar e = made()\n\(body)\n}" + enemyAndStats
}

struct FieldAssignmentTests {
    @Test(arguments: [
        ("l.armor = 1", ErrorCode.changeOfPartOfLet(name: "l"), "l"),
        ("l.stats.hp += 1", .changeOfPartOfLet(name: "l"), "l"),
        ("l.stats = Stats(alive: true, hp: 50)", .changeOfPartOfLet(name: "l"), "l"),
        ("p.stats.hp = 1", .changeOfBorrowedParameter(name: "p", type: "Enemy"), "p"),
        ("e.stats.alive = false", .changeOfLetField(field: "alive"), "alive"),
        ("e.stats.mana = 1", .noSuchField(type: "Stats", field: "mana"), "mana"),
        ("e.armor = true", .typeMismatch(expected: "Int", found: "Bool"), "true"),
        ("e.stats = made()", .typeMismatch(expected: "Stats", found: "Enemy"), "made()"),
        ("made().armor = 1", .assignToTemporary(temporary: "made()"), "made()"),
        ("_.armor = 1", .assignToUnderscore, "_"),
        ("Enemy.armor = 1", .fieldThroughType(name: "armor", type: "Enemy"), "armor"),
        ("made.armor = 1", .assignToFunction(name: "made"), "made"),
        ("nope.armor = 1", .notDeclared(name: "nope"), "nope"),
        ("Int.armor = 1", .noSuchMember(type: "Int", name: "armor"), "armor"),
    ])
    func `a field's assignment needs a 'var' local or a 'var' field, and a value of its type`(
        body: borrowing String,
        expected: borrowing ErrorCode,
        covered: borrowing String,
    ) {
        // Check the body.
        let source = source(running: body)
        let reported = diagnostics(source)

        // The one error covers the binding, the field or the value that is wrong.
        #expect(reported.map(\.code) == [copy expected])
        #expect(coveredText(reported, in: source) == [copy covered])
    }

    @Test(arguments: [
        ("l.mana = 1", ErrorCode.noSuchField(type: "Enemy", field: "mana"), "mana"),
        ("p.mana = 1", .noSuchField(type: "Enemy", field: "mana"), "mana"),
        ("l.stats.alive = false", .changeOfLetField(field: "alive"), "alive"),
        ("made().mana = 1", .noSuchField(type: "Enemy", field: "mana"), "mana"),
        ("nope().armor = 1", .notDeclared(name: "nope"), "nope"),
    ])
    func `what a target names is checked before whether its root may change part by part`(
        body: borrowing String,
        expected: borrowing ErrorCode,
        covered: borrowing String,
    ) {
        // Check the body.
        let source = source(running: body)
        let reported = diagnostics(source)

        // The one error covers the name.
        #expect(reported.map(\.code) == [copy expected])
        #expect(coveredText(reported, in: source) == [copy covered])
    }

    @Test(arguments: [
        ("b.stats.hp = 1", ErrorCode.changeOfLetField(field: "stats"), "stats"),
        ("b.level *= 2", .changeOfLetField(field: "level"), "level"),
        ("b.stats.hp /= 2", .changeOfLetField(field: "stats"), "stats"),
        ("b.stats.mana = 1", .noSuchField(type: "Stats", field: "mana"), "mana"),
        ("b.stats.look = 1", .assignToMethod(name: "look", type: "Stats"), "look"),
    ])
    func `a 'let' field anywhere on the target's path rules out a change of what the target names`(
        body: borrowing String,
        expected: borrowing ErrorCode,
        covered: borrowing String,
    ) {
        // Check the body on a struct whose fields are 'let'.
        let source = """
            func main() {
            var b = Boss(stats: Stats(alive: true, hp: 1), level: 4)
            \(body)
            }
            struct Boss(let stats: Stats, let level: Int)
            """ + enemyAndStats
        let reported = diagnostics(source)

        // The one error covers the field, or the name that is no field.
        #expect(reported.map(\.code) == [copy expected])
        #expect(coveredText(reported, in: source) == [copy covered])
    }

    @Test func `a 'let' declared without a value is given one whole, never field by field`() {
        let source = "func main() {\nlet l: Enemy\nl.armor = 1\n}" + enemyAndStats
        #expect(errors(source) == [.changeOfPartOfLet(name: "l")])
    }

    @Test func `the value is checked even where the field can't be assigned`() {
        let expected: [ErrorCode] = [.changeOfPartOfLet(name: "l"), .notDeclared(name: "nope")]
        #expect(errors(source(running: "l.armor = nope")) == expected)
    }
}
