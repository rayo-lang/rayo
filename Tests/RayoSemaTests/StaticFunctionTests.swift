import RayoCheckedModule
import RayoDiagnostics
import RayoSema
import RayoSemaTestSupport
import RayoSyntax
import RayoSyntaxTestSupport
import Testing

/// `Enemy`, with two static functions that make one through `Self`, and one that overloads `boss` by its label.
private let enemy = """
    struct Enemy(var hp: Int, let armor: Int) {
        static func grunt() -> Self { Self(hp: 10, armor: 0) }
        static func boss(hp: Int) -> Enemy {
            let made: Self = Self(hp: hp, armor: 5)
            return consume made
        }
        static func boss(armor: Int) -> Enemy { Enemy.boss(hp: 300) }
        static func twice(_ e: Self) -> Int { e.hp + e.hp }
    }
    """

@Suite("Static functions in a struct's body")
struct StaticFunctionTests {
    @Test func `a call through the type reaches its static function, chosen among overloads by the arguments`() {
        #expect(errorLines(inMain: """
            let a = Enemy.boss(hp: 300)
            let b = Enemy.boss(armor: 2)
            let c = Enemy.grunt()
            _ = Enemy.twice(consume c)
            _ = consume a
            _ = consume b
            """, beside: enemy) == [])
    }

    @Test func `a static function's body calls the type's static functions by name, through 'Self' and the type`() {
        #expect(diagnostics("""
            func main() {
                _ = Enemy.all()
            }
            struct Enemy(var hp: Int) {
                static func grunt() -> Enemy { Enemy(hp: 1) }
                static func all() -> Int {
                    grunt().hp + Self.grunt().hp + Enemy.grunt().hp
                }
            }
            """).map(\.description) == [])
    }

    @Test func `two static functions that differ only in a parameter's type are each reached by their own calls`() {
        #expect(errorLines(inMain: """
            let a: Int = S.pick(1)
            let b: Bool = S.pick(true)
            _ = a
            _ = b
            """, beside: """
            struct S {
                static func pick(_ x: Int) -> Int { x }
                static func pick(_ x: Bool) -> Bool { x }
            }
            """) == [])
    }

    @Test func `a static function whose declaration failed reports nothing more where it is called`() {
        let lines = errorLines(inMain: "_ = Enemy.boss(hp: 1)", beside: """
            struct Enemy(var hp: Int) {
                static func boss(hp: ) -> Enemy { Enemy(hp: 1) }
                static func grunt() -> Enemy { boss(hp: 2) }
            }
            """)
        #expect(lines.count == 1)
        #expect(lines.allSatisfy { $0.contains("error[E0109]") })
    }

    @Test func `two structs' static functions of one name and signature are each their own struct's`() {
        #expect(diagnostics("""
            func main() {
                let a: A = A.make()
                let b: B = B.make()
                _ = consume a
                _ = consume b
            }
            struct A {
                static func make() -> A { A() }
            }
            struct B {
                static func make() -> B { B() }
            }
            """).map(\.description) == [])
    }

    @Test func `two static functions of one name, labels and types are reported, as two functions are`() {
        #expect(diagnostics("""
            struct S {
                static func make() {}
                static func make() {}
            }
            """).map(\.description) == ["3:17: error[E0202]: 'S.make()' is declared more than once"])
    }

    @Test func `a static function's name is its type's own, so a program's function may share it`() {
        #expect(diagnostics("""
            func make() -> Int { 1 }
            struct S {
                static func make() -> Int { 2 }
            }
            """).map(\.description) == [])
    }

    @Test func `a static function is declared as its struct's, and a function of one name as its module's`() throws {
        let source = """
            func main() {
                _ = make() + S.make()
            }
            func make() -> Int { 1 }
            struct S {
                static func make() -> Int { 2 }
            }
            """
        let input = ParsedModule([parseSource(source).file])
        let program = Checker.check(input, seeing: .init([standInPrelude], named: .std), for: .host).module
        let declared = program.functions.ids.map { program.functions[$0] }.filter { $0.module == .main }
        let module = try #require(declared.first { $0.name == "make()" })
        #expect(module.owner == .module)
        #expect(module.ownName == "make")
        let member = try #require(declared.first { $0.name == "S.make()" })
        #expect(member.ownName == "make")
        guard case .staticFunction(let owner) = member.owner else {
            Issue.record("S.make() is declared as \(member.owner)")
            return
        }
        #expect(owner.description == "S")
    }

    @Test func `with a static function and a program's function that fit equally, the struct's body takes its own`() {
        #expect(diagnostics("""
            func pick(_ x: Int) -> Bool { true }
            struct S {
                static func pick(_ x: Int) -> Int { x }
                static func run() -> Int { pick(1) + 1 }
            }
            """).map(\.description) == [])
    }

    @Test func `a call whose arguments fit only the program's function reaches it past the static function`() {
        #expect(diagnostics("""
            func scale(_ x: Bool) -> Int { 1 }
            struct S {
                static func scale(_ x: Int) -> Int { x }
                static func run() -> Int { scale(true) }
            }
            """).map(\.description) == [])
    }

    @Test func `'Self' names the struct in its body, as a type and as what a call makes`() {
        #expect(diagnostics("func main() {\n    _ = Enemy.boss(hp: 1)\n}\n" + enemy).map(\.description) == [])
    }

    @Test(arguments: [
        "func f(_ e: Self) {}",
        "func f() -> Self {}",
        "func f() {\n    let x: Self = 1\n}",
        "func f() {\n    _ = Self()\n}",
        "func f() {\n    _ = Self.make()\n}",
    ])
    func `'Self' outside a type's body is reported where it is written`(source: String) {
        let reported = diagnostics(source)
        #expect(reported.map(\.code) == [.selfOutsideType])
        #expect(coveredText(reported, in: source) == ["Self"])
    }

    @Test func `the error for 'Self' outside a type's body says what it names`() {
        #expect(diagnostics("func f(_ e: Self) {}").map(\.description) == [
            "1:13: error[E0415]: 'Self' names the type of the body it's written in, and this is in no body of a type "
                + "or an extension",
        ])
    }

    @Test func `a field named in a static function's body is reported, as a static member can't reach it`() {
        #expect(diagnostics("""
            struct S(var hp: Int) {
                static func f() -> Int { hp }
            }
            """).map(\.description) == [
            "2:30: error[E0416]: 'hp' is an instance member of S, which a static function can't reach",
        ])
    }

    @Test func `a static function named, not called, in a static function's body is a function, not a value`() {
        #expect(diagnostics("""
            struct S(var v: Int) {
                static func v() -> Int { 1 }
                static func grunt() -> Int { 2 }
                static func f() {
                    let g = grunt
                    let w = v
                }
            }
            """).map(\.code) == [.functionAsValue(name: "grunt"), .functionAsValue(name: "v")])
    }

    @Test(arguments: ["struct N(var next: *Self, var count: Int)", "struct N(var next: [2 of *Self])"])
    func `'Self' names the struct in its fields' types`(declaration: String) {
        #expect(diagnostics(declaration).map(\.description) == [])
    }

    @Test func `a field of type 'Self' makes the struct contain itself`() {
        #expect(diagnostics("struct N(var next: Self)").map(\.description) == [
            "1:8: error[E0239]: 'N' contains itself",
        ])
    }

    @Test func `a static function's body reaches a program's function that has a field's name`() {
        #expect(diagnostics("""
            func hp() -> Int { 1 }
            struct S(var hp: Int) {
                static func f() -> Int { hp() }
            }
            """).map(\.description) == [])
    }

    @Test func `a static function reached through a value is reported, naming the type to call it on`() {
        #expect(errorLines(inMain: """
            let e = Enemy.grunt()
            _ = e.grunt()
            """, beside: enemy) == [
            "3:5: error[E0417]: 'grunt' is a static member of Enemy; call it on the type, as 'Enemy.grunt'",
        ])
    }

    @Test func `a type's member that no static function has is reported`() {
        #expect(errorLines(inMain: "_ = Enemy.spawn()", beside: enemy) == [
            "2:11: error[E0270]: Enemy has no member 'spawn'",
        ])
    }

    @Test func `'static' on a function outside a type's body is reported, and the function is still declared`() {
        #expect(diagnostics("""
            func main() {
                f()
            }
            static func f() {}
            """).map(\.description) == [
            "4:1: error[E0414]: 'static' declares a member of a type, so it needs the body of a type or an extension",
        ])
    }
}
