import RayoDiagnostics
import Testing

/// `Enemy`, with a plain, a `mutating` and a `consuming` method, and a static function that makes one.
private let enemy = """
    struct Enemy(var hp: Int, let armor: Int) {
        func isAlive() -> Bool { hp > 0 }
        mutating func takeHit(_ damage: Int) { hp -= damage }
        consuming func loot() -> Int { hp + armor }
        static func grunt() -> Self { Self(hp: 10, armor: 0) }
    }
    func makeEnemy() -> Enemy { Enemy(hp: 7, armor: 2) }
    """

/// The errors that a struct `S(var hp: Int, let armor: Int)` whose body holds `members` reports, each as its
/// position, code and message, where the struct's declaration starts on line 1.
private func errorLines(inStructBody members: String) -> [String] {
    diagnostics("struct S(var hp: Int, let armor: Int) {\n\(members)\n}").map(\.description)
}

@Suite("Declaring methods")
struct MethodDeclarationTests {
    @Test func `methods that differ only in how they take 'self' are reported, naming both`() {
        #expect(errorLines(inStructBody: "    func f() -> Int { 1 }\n    mutating func f() -> Int { 2 }") == [
            "3:19: error[E0418]: 'S.f()' and 'mutating S.f()' differ only in how they take 'self', "
                + "so no call could tell them apart",
        ])
    }

    @Test func `a method whose declaration failed reports nothing more where a value or the type calls it`() {
        let lines = errorLines(inMain: "let e = Enemy(hp: 1)\n_ = e.boss(hp: 1)\n_ = Enemy.boss(hp: 1)", beside: """
            struct Enemy(var hp: Int) {
                func boss() -> Int { 1 }
                func boss(hp: ) -> Int { 1 }
                func grunt() -> Int { boss(hp: 2) }
            }
            """)
        #expect(lines.count == 1)
        #expect(lines.allSatisfy { $0.contains("error[E0109]") })
    }

    @Test func `a field and a method of one name are reported, while a field and a static function aren't`() {
        #expect(errorLines(inStructBody: "    func hp() -> Int { 1 }\n    static func armor() -> Int { 2 }") == [
            "2:10: error[E0419]: S has a field and a method both called 'hp'",
        ])
    }

    @Test(arguments: [
        (
            "mutating func f() {}",
            "1:1: error[E0420]: 'mutating' declares a method, so it needs the body of a type or an extension",
        ),
        (
            "consuming func f() {}",
            "1:1: error[E0420]: 'consuming' declares a method, so it needs the body of a type or an extension",
        ),
        (
            "struct S {\n    static mutating func f() {}\n}",
            "2:12: error[E0421]: 'mutating' can't be written with 'static'",
        ),
        (
            "struct S {\n    consuming static func f() {}\n}",
            "2:15: error[E0421]: 'static' can't be written with 'consuming'",
        ),
        (
            "struct S {\n    mutating consuming func f() {}\n}",
            "2:14: error[E0421]: 'consuming' can't be written with 'mutating'",
        ),
    ])
    func `'mutating' and 'consuming' outside a type's body, or beside 'static' or each other, are reported`(
        source: borrowing String,
        error: borrowing String,
    ) {
        #expect(diagnostics(copy source).map(\.description) == [copy error])
    }
}

@Suite("'self' and names in a method's body")
struct MethodBodyTests {
    @Test(arguments: [
        "        hp = 1", "        self.hp -= 1", "        self = S(hp: 0, armor: 0)", "        f(mutable self)",
    ])
    func `a change of 'self' in a plain method says to declare the method 'mutating'`(statement: String) {
        let members = "    func plain() {\n\(statement)\n    }\n    static func f(_ s: mutable &S) {}"
        #expect(errorLines(inStructBody: members).map { $0.drop { $0 != " " } } == [
            " error[E0423]: 'self' can't change in a method that isn't 'mutating'; declare the method 'mutating'",
        ])
    }

    @Test func `a 'mutating' method can't change a 'let' field, as code outside the struct can't`() {
        #expect(errorLines(inStructBody: "    mutating func f() { armor = 2 }") == [
            "2:25: error[E0252]: 'armor' is a 'let' field, so it can't change",
        ])
    }

    @Test func `a bare call of a 'mutating' method in a plain method is the error for changing 'self'`() {
        #expect(errorLines(inStructBody: "    mutating func hit() { hp -= 1 }\n    func f() { hit() }") == [
            "3:16: error[E0423]: 'self' can't change in a method that isn't 'mutating'; "
                + "declare the method 'mutating'",
        ])
    }

    @Test func `'self' outside a type's body is reported`() {
        #expect(diagnostics("func f() {\n    _ = self\n}").map(\.description) == [
            "2:9: error[E0422]: 'self' names a method's receiver, and this is in no method's body",
        ])
    }

    @Test(arguments: [
        ("_ = self.hp", "3:27: error[E0426]: 'self' names a method's receiver, and a static function has none"),
        (
            "_ = isAlive()",
            "3:27: error[E0416]: 'isAlive' is an instance member of S, which a static function can't reach",
        ),
    ])
    func `'self' and a method named in a static function's body are reported, naming what they name`(
        body: String, error: String,
    ) {
        let members = "    func isAlive() -> Bool { true }\n    static func f() { \(body) }"
        #expect(errorLines(inStructBody: members) == [error])
    }

    @Test(arguments: [
        ("func f(_ s: S) { let q = s.hit }", "2:32: error[E0427]: 'hit' is a method of S, not a value"),
        ("func f() { let q = hit }", "2:24: error[E0427]: 'hit' is a method of S, not a value"),
        ("static func f() { let q = hit }", "2:31: error[E0427]: 'hit' is a method of S, not a value"),
        ("mutating func f() { self.hit = 1 }", "2:30: error[E0428]: 'hit' is a method of S, so it can't change"),
        ("mutating func f() { hit = 1 }", "2:25: error[E0428]: 'hit' is a method of S, so it can't change"),
        ("static func f() { hit = 1 }", "2:23: error[E0428]: 'hit' is a method of S, so it can't change"),
    ])
    func `a method that is named and not called is reported as a method`(function: String, error: String) {
        #expect(errorLines(inStructBody: "    \(function)\n    func hit() -> Int { 1 }") == [error])
    }

    @Test func `an enum's method that is named and not called is reported as a method`() {
        #expect(diagnostics("""
            enum E {
                case idle
                func hit() -> Int { 1 }
            }
            func f(_ e: E) { let q = e.hit }
            """).map(\.code) == [.methodAsValue(name: "hit", type: "E")])
    }

    @Test(arguments: [
        // A static member of the struct.
        ("struct S { TESTS\nstatic func hit(x: Int) -> Int { x } }", ErrorCode.functionAsValue(name: "hit")),
        ("enum S { case hit, other\nTESTS }", .functionAsValue(name: "hit")),
        // A declaration of the module.
        ("struct S { TESTS }\nfunc hit(x: Int) -> Int { x }", .functionAsValue(name: "hit")),
        ("struct S { TESTS }\nstruct hit(var a: Int)", .typeAsValue(name: "hit")),
        // One that failed, whose own error is the only one.
        ("struct S { TESTS }\nfunc hit(x: ) -> Int { 1 }", .missingType(found: .token(")"))),
        ("struct S { TESTS }\nstruct hit(var a: )", .missingType(found: .token(")"))),
        ("struct S { TESTS }\nstatic if 1 { func hit() {} }", .unsupportedStaticCondition),
    ])
    func `a name that isn't called skips a method for what else has the name`(source: String, error: ErrorCode) {
        for function in ["func f() { let q = hit }", "static func f() { let q = hit }"] {
            let members = "\(function)\nfunc hit() -> Int { 1 }"
            #expect(errors(source.replacing("TESTS", with: members)) == [error], "\(function)")
        }
    }

    @Test func `a method whose declaration failed reports nothing more where it is named and not called`() {
        let enemy = """
            struct Enemy(var hp: Int) {
                func boss(hp: ) -> Int { 1 }
                func grunt() { let q = boss }
            }
            """
        let lines = errorLines(inMain: "let e = Enemy(hp: 1)\nlet q = e.boss", beside: enemy)
        #expect(lines.count == 1)
        #expect(lines.allSatisfy { $0.contains("error[E0109]") })
    }

    @Test func `with a program's function of the name, a static function's body calls it, not the method`() {
        // The program's function returns `Int` and the method `Bool`, so a call of the method would be a type error.
        let source = """
            func isAlive() -> Int { 0 }
            struct S(var hp: Int) {
                func isAlive() -> Bool { true }
                static func f() -> Int { isAlive() }
            }
            """
        #expect(diagnostics(source).map(\.description) == [])
    }
}

@Suite("Receivers of a method's call")
struct ReceiverErrorTests {
    @Test(arguments: [
        ("e.takeHit(1)", "3:1: error[E0295]: 'e' is a 'let', so it can't change; declare it 'var'"),
        ("ref let r = &e\nr.takeHit(1)", "4:1: error[E0296]: 'r' is a 'ref let', so it can't change"),
        (
            "var w = W(e: Enemy.grunt(), fixed: Enemy.grunt())\nw.fixed.takeHit(1)",
            "4:3: error[E0252]: 'fixed' is a 'let' field, so it can't change",
        ),
        (
            "let a = [Enemy.grunt()]\na[0].takeHit(1)",
            "4:1: error[E0295]: 'a' is a 'let', so it can't change; declare it 'var'",
        ),
    ])
    func `a 'mutating' call on a place that can't change is the error for that place, which names it`(
        body: borrowing String,
        error: borrowing String,
    ) {
        // Run the body beside a struct that holds an enemy in a field of each kind.
        let declarations = "struct W(var e: Enemy, let fixed: Enemy)\n" + enemy
        let source = "func main() {\nlet e = Enemy.grunt()\n\(body)\n}\n" + declarations

        // Expect the one error, beside any warning of a value that is never read.
        #expect(diagnostics(source).map(\.description).filter { !$0.contains("never read") } == [copy error])
    }

    @Test func `a 'mutating' call on a '&T' parameter is the error for changing it`() {
        #expect(diagnostics("func f(_ e: &Enemy) {\n    e.takeHit(1)\n}\n" + enemy).map(\.description) == [
            "2:5: error[E0230]: 'e' is a '&Enemy' parameter, so it can't change; take it as 'mutable &Enemy'",
        ])
    }

    @Test func `a 'mutating' call on a temporary names it, and says to store it in a 'var'`() {
        #expect(errorLines(inMain: "makeEnemy().takeHit(5)", beside: enemy) == [
            "2:1: error[E0291]: changing 'makeEnemy()' does nothing, since it's dropped right after; "
                + "store it in a 'var' first",
        ])
    }

    @Test func `a 'mutating' call on part of a temporary is the error for changing the temporary`() {
        let declarations = "struct Pair(var e: Enemy)\n" + enemy
        #expect(errorLines(inMain: "Pair(e: makeEnemy()).e.takeHit(5)", beside: declarations) == [
            "2:1: error[E0291]: changing 'Pair(e: makeEnemy())' does nothing, since it's dropped right after; "
                + "store it in a 'var' first",
        ])
    }

    @Test(arguments: ["Pair(e: Enemy.grunt()).e.isAlive()", "Pair(e: Enemy.grunt()).e.loot()"])
    func `a field of a value that no local holds is no receiver`(call: String) {
        #expect(errorLines(inMain: "_ = \(call)", beside: "struct Pair(var e: Enemy)\n" + enemy) == [
            "2:5: error[E0425]: calling a method on part of a value that no local holds isn't supported; "
                + "put the value in a 'let' first",
        ])
    }

    // What an `unsafe` gives is a value whole, wherever it lies, so a plain method borrows it. A `consuming` one would
    // take the part out of the value around it.
    @Test(arguments: ["Pair(e: makeEnemy())", "(if c { p } else { q })", "(if c { p } else { Pair(e: makeEnemy()) })"])
    func `a field that an 'unsafe' gives is a receiver of a plain method`(pair: String) {
        let locals = "let p = Pair(e: makeEnemy())\nlet q = Pair(e: makeEnemy())\nlet c = p.e.hp > q.e.hp"
        let calls = "_ = (unsafe { \(pair).e }).isAlive()\n_ = (unsafe \(pair).e).isAlive()"
        let source = "func main() {\n\(locals)\nif c {}\n\(calls)\n}\nstruct Pair(var e: Enemy)\n\(enemy)"
        #expect(diagnostics(source).map(\.description) == [])
    }

    @Test(arguments: ["(unsafe { Pair(e: makeEnemy()).e })", "(unsafe Pair(e: makeEnemy()).e)"])
    func `a field of a value that no local holds is no receiver of a 'consuming' method through an 'unsafe'`(
        receiver: String,
    ) {
        let lines = errorLines(inMain: "_ = \(receiver).loot()", beside: "struct Pair(var e: Enemy)\n" + enemy)
        #expect(lines.map { $0.drop { $0 != "e" } } == [
            "error[E0425]: calling a method on part of a value that no local holds isn't supported; "
                + "put the value in a 'let' first",
        ])
    }

    @Test func `a call of a method the struct doesn't declare names the method and the struct`() {
        #expect(errorLines(inMain: "let e = Enemy.grunt()\ne.vanish()", beside: enemy) == [
            "3:3: error[E0270]: Enemy has no member 'vanish'",
        ])
    }

    @Test func `a method reached through the type is reported as one called on a value`() {
        #expect(errorLines(inMain: "Enemy.takeHit(5)", beside: enemy) == [
            "2:7: error[E0424]: 'takeHit' is a method of Enemy; call it on a value of the type",
        ])
    }

    @Test func `a method's result that isn't used is the unused-value error, as a function's is`() {
        #expect(errorLines(inMain: "let e = Enemy.grunt()\ne.isAlive()", beside: enemy) == [
            "3:1: error[E0235]: the Bool value isn't used; write '_ =' before it to drop it",
        ])
    }
}
