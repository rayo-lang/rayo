import RayoCheckedModule
@testable import RayoSema
import RayoSyntaxTestSupport
import Testing

struct DeclaredModuleTests {
    @Test func `a module beside a prelude sees its functions, and the module alone still doesn't`() {
        // Declare a module, and see it beside a prelude that declares another function.
        let (module, errors) = declared("func own() {}")
        let (prelude, preludeErrors) = declared("func shared() {}", named: .std)
        let exported = FunctionChecker(of: prelude, beside: .none, reporting: preludeErrors).exportedDeclarations()
        let seen = module.seeing(exported, reporting: errors)

        // Only the module beside the prelude finds the prelude's function.
        #expect(seen.declarations.functions(named: "shared").count == 1)
        #expect(module.declarations.functions(named: "shared").isEmpty)
        #expect(errors.list.isEmpty)
    }

    @Test func `a C function that the prelude declares with other types fails only beside the prelude`() throws {
        // Declare one C symbol in two modules, with two sets of types.
        let (module, errors) = declared("extern(c) func f(_ n: Int32)")
        let (prelude, preludeErrors) = declared("extern(c) func f(_ n: Int64)", named: .std)
        let exported = FunctionChecker(of: prelude, beside: .none, reporting: preludeErrors).exportedDeclarations()
        let seen = module.seeing(exported, reporting: errors)

        // Beside the prelude, the module's function fails and is reported once.
        let id = try #require(module.functionIDs.first)
        #expect(seen.hasFailed(id))
        #expect(!module.hasFailed(id))
        #expect(errors.list.count == 1)
    }
}

/// What the module `name` whose one file is `source` declares, and the list its errors go into.
private func declared(
    _ source: consuming String,
    named name: consuming ModuleName = .main,
) -> (module: DeclaredModule, errors: ErrorList) {
    let types = DeclaredTypes(of: .init([parseSource(source).file], named: name), for: .host)
    return (DeclaredModule(declaring: types), types.errors)
}
