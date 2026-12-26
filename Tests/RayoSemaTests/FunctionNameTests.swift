import RayoCheckedModule
import RayoDiagnostics
import RayoSema
import RayoSemaTestSupport
import RayoSyntax
import RayoSyntaxTestSupport
import Testing

struct FunctionNameTests {
    @Test func `a function has a name of its own, and is shown by its type's name, its own and its parameters`() {
        // Declare a function of each kind.
        let declared = declarations(in: """
            extern(c) func abs(_ value: CInt) -> CInt
            func main() {}
            func boss(_ power: Int, by other: &Enemy) {}
            struct Enemy(let health: Int) {
                static func boss() -> Enemy { Enemy(health: 9) }
                func boss(_ power: Int) {}
            }
            enum Shape { case circle(radius: Int), empty }
            """)

        // Functions that share a name of their own are shown by their type and parameters.
        #expect(Set(declared.map { "\($0.ownName): \($0.name)" }) == [
            "abs: abs(_: Int32)",
            "main: main()",
            "boss: boss(_: Int, by: &Enemy)",
            "Enemy: Enemy(health: Int)",
            "boss: Enemy.boss()",
            "boss: Enemy.boss(self: &Enemy, _: Int)",
            "circle: Shape.circle(radius: Int)",
            "empty: Shape.empty()",
        ])
    }

    @Test func `a function's shown name follows its own name, its parameters and its owner`() throws {
        // Take a static function's declaration.
        let declared = declarations(in: """
            struct Enemy(let health: Int) {
                static func boss(_ power: Int) {}
            }
            """)
        var function = try #require(declared.first { $0.ownName == "boss" })

        // Change each part in turn.
        function.ownName = "grunt"
        #expect(function.name == "Enemy.grunt(_: Int)")
        function.parameters = []
        #expect(function.name == "Enemy.grunt()")
        function.owner = .module
        #expect(function.name == "grunt()")
    }

    @Test(arguments: [
        "func _() {}",
        "struct S {\n    func _() {}\n}",
        "struct S {\n    static func _() {}\n}",
        "enum E {\n    case a\n    func _() {}\n}",
    ])
    func `'_' can't name a function, a method or a static function`(declaration: borrowing String) {
        // The one error covers the name.
        let reported = diagnostics(copy declaration)
        #expect(reported.map(\.code) == [.underscoreDeclared])
        #expect(coveredText(reported, in: copy declaration) == ["_"])
    }

    @Test func `a function named '_' declares no name, and its body is still checked`() {
        #expect(errors("func main() { _() }\nfunc _() { nope() }\nfunc _() {}") == [
            .notDeclared(name: "_"), .underscoreDeclared, .notDeclared(name: "nope"), .underscoreDeclared,
        ])
    }

    @Test(arguments: [
        ("extern(c) func _()", [ErrorCode.underscoreDeclared]),
        ("extern(c) func _()\nextern(c) func _()", [.underscoreDeclared, .underscoreDeclared]),
        ("extern(d) func _()", [.unknownExternLanguage(language: "d"), .underscoreDeclared]),
    ])
    func `'_' can't name a C function, which fails`(declaration: borrowing String, expected: borrowing [ErrorCode]) {
        #expect(errors(copy declaration) == copy expected)
        #expect(declarations(in: copy declaration).isEmpty)
    }

    @Test(arguments: [
        "func _( {\n}",
        "extern(c) func _(",
        "struct S {\n    func _( {\n    }\n}",
        "enum E {\n    case a, _(x: )\n}",
    ])
    func `a function or a case that failed to parse can't be named '_' either`(declaration: borrowing String) {
        // Leave out what failed to parse, which the parser reports.
        let reported = diagnostics(copy declaration).filter { $0.code == .underscoreDeclared }
        #expect(coveredText(reported, in: copy declaration) == ["_"])
    }
}

/// The declaration of each function that `source`, the program's one file, declares.
private func declarations(in source: consuming String) -> [FunctionDeclaration] {
    let input = ParsedModule([parseSource(source).file])
    let program = Checker.check(input, seeing: .init([standInPrelude], named: .std), for: .host).module
    return program.functions.ids.map { program.functions[$0] }.filter { $0.module == .main }
}
