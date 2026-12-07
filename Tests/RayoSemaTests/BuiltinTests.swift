@testable import RayoSema
import RayoCheckedProgram
import RayoSyntax
import Testing

struct BuiltinTests {
    @Test(arguments: Builtin.scalarBuiltins)
    func `the prelude gives each built-in where a call finds it, a function by its name and an initializer in its type`(
        builtin: Builtin,
    ) {
        var declarations = Declarations(names: TopLevelNames(of: []), for: .host)
        declarations.declarePrelude([])

        let found = if let type = builtin.initializedType {
            initializers(of: type, in: declarations)
        } else {
            declarations.functions(named: builtin.name.spelling)
        }
        let isEachBuiltin = found.allSatisfy(\.isBuiltin)
        #expect(isEachBuiltin)
        #expect(found.map(\.description).contains(Signature(of: builtin).description))
    }

    @Test(arguments: Builtin.scalarBuiltins)
    func `a call of a built-in names it as its signature does`(builtin: Builtin) {
        #expect(Callee.builtin(builtin).name(in: FunctionTable()) == Signature(of: builtin).description)
    }

    @Test func `a prelude function is called by its own name`() {
        #expect(BuiltinName.function("print").spelling == "print")
    }

    @Test func `an initializer of a prelude type is a member of the type, and no function`() {
        var declarations = Declarations(names: TopLevelNames(of: []), for: .host)
        declarations.declarePrelude([])

        #expect(initializers(of: .scalar(.int8), in: declarations).map(\.description) == [
            "Int8(_: Int)", "Int8(_: UInt)", "Int8(_: Int8)", "Int8(_: Int16)", "Int8(_: Int32)", "Int8(_: Int64)",
            "Int8(_: UInt8)", "Int8(_: UInt16)", "Int8(_: UInt32)", "Int8(_: UInt64)",
        ])
        #expect(initializers(of: .uint, in: declarations).map(\.description).prefix(3) == [
            "UInt(_: Int)", "UInt(_: UInt)", "UInt(_: Int8)",
        ])
        #expect(initializers(of: .bool, in: declarations).isEmpty)
        #expect(declarations.functions(named: "Int").isEmpty)
    }

    @Test func `'print' borrows an Int, a UInt or a Bool`() {
        var declarations = Declarations(names: TopLevelNames(of: []), for: .host)
        declarations.declarePrelude([])

        let prints = declarations.functions(named: "print").map(\.description)
        #expect(prints == ["print(_: &Int)", "print(_: &UInt)", "print(_: &Bool)"])
    }

    @Test(arguments: ["func Int() {}", "struct Int"])
    func `a struct or a function of the file shadows a prelude type`(source: String) {
        let topLevel = TopLevelDeclarations(of: Parser.parse(source).file.items, for: .host, reporting: ErrorList())
        let declarations = Declarations(names: TopLevelNames(of: topLevel.kept), for: .host)

        #expect(declarations.preludeType(named: "Int") == nil)
        #expect(declarations.preludeType(named: "UInt") == .uint)
    }
}

/// The initializers that `declarations` gives the prelude type `type` as its members, none where it has none.
private func initializers(of type: RayoType, in declarations: Declarations) -> [Signature] {
    guard case .initializers(.overloads(let initializers))? = declarations.member(named: "init", of: type) else {
        return []
    }
    return initializers
}
