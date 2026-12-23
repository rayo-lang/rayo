import RayoCheckedModule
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
}

/// The declaration of each function that `source`, the program's one file, declares.
private func declarations(in source: consuming String) -> [FunctionDeclaration] {
    let input = ParsedModule([parseSource(source).file])
    let program = Checker.check(input, seeing: .init([standInPrelude], named: .std), for: .host).module
    return program.functions.ids.map { program.functions[$0] }.filter { $0.module == .main }
}
