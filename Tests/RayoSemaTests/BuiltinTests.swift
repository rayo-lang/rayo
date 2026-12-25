@testable import RayoSema
import RayoCheckedModule
import RayoSyntax
import RayoSyntaxTestSupport
import Testing

struct BuiltinTests {
    @Test(arguments: Builtin.scalarBuiltins)
    func `the prelude gives each built-in that takes scalars as an initializer of the type it converts to`(
        builtin: consuming Builtin,
    ) throws {
        // Find the initializers of the type it converts to.
        let type = try #require(builtin.initializedType)
        let found = initializers(of: type, in: declarations(of: ""))

        // Each is a built-in, and this one is among them.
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
        let declarations = declarations(of: "")

        // A number type has one for each number type.
        #expect(initializers(of: .scalar(.int8), in: declarations).map(\.description) == [
            "Int8(_: Int)", "Int8(_: UInt)", "Int8(_: Int8)", "Int8(_: Int16)", "Int8(_: Int32)", "Int8(_: Int64)",
            "Int8(_: UInt8)", "Int8(_: UInt16)", "Int8(_: UInt32)", "Int8(_: UInt64)",
            "Int8(_: Float)", "Int8(_: Double)",
        ])
        #expect(initializers(of: .uint, in: declarations).map(\.description).prefix(3) == [
            "UInt(_: Int)", "UInt(_: UInt)", "UInt(_: Int8)",
        ])

        // Bool has none, and no function has a type's name.
        #expect(initializers(of: .bool, in: declarations).isEmpty)
        #expect(declarations.functions(named: "Int").isEmpty)
    }

    @Test(arguments: ["func Int() {}", "struct Int"])
    func `a struct or a function of the file shadows a prelude type`(source: borrowing String) {
        let declarations = declarations(of: source)

        #expect(declarations.preludeType(named: "Int") == nil)
        #expect(declarations.preludeType(named: "UInt") == .uint)
    }
}

/// What the module whose one file is `source` declares, beside a prelude with no functions of its own.
private func declarations(of source: borrowing String) -> Declarations {
    let module = ParsedModule([parseSource(copy source).file])
    return ModuleChecker.checkedModule(module, beside: .init([], named: .std), for: .host).module.declarations
}

/// The initializers that `declarations` gives the prelude type `type` as its members, none where it has none.
private func initializers(
    of type: borrowing RayoType,
    in declarations: borrowing Declarations,
) -> [Signature] {
    let member = declarations.typeMember(named: "init", of: copy type)
    guard case .initializers(.overloads(let initializers))? = member else {
        return []
    }
    return initializers
}
