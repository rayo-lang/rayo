import RayoCheckedModule
@testable import RayoSema
import RayoSyntaxTestSupport
import Testing

struct DeclaredModuleTests {
    @Test func `a module sees its prelude's functions, and numbers its own after them`() throws {
        // Declare a module beside a prelude that declares two functions.
        let prelude = declared("func shared() {}\nfunc other() {}", named: .std)
        let module = declared("func own() {}", beside: exported(from: prelude)).module

        // The module finds the prelude's functions and its own.
        #expect(module.declarations.functions(named: "shared").count == 1)
        #expect(module.declarations.functions(named: "own").count == 1)
        #expect(prelude.module.functionIDs.map(\.index) == [0, 1])
        #expect(module.functionIDs.map(\.index) == [2])
    }

    @Test func `a C function that the prelude declares with other types fails as the module declares it`() throws {
        // Declare one C symbol in two modules, with two sets of types.
        let prelude = declared("extern(c) func f(_ n: Int64)", named: .std)
        let (module, errors) = declared("extern(c) func f(_ n: Int32)", beside: exported(from: prelude))

        // The module's fails and is reported once, and the prelude's stands.
        #expect(module.hasFailed(try #require(module.functionIDs.first)))
        #expect(!prelude.module.hasFailed(try #require(prelude.module.functionIDs.first)))
        #expect(errors.list.count == 1)
    }

    @Test(arguments: ["func f(_ n: Nope) {}", "func f() { nope }", "func f(a: ) {}"])
    func `a use of a prelude function that failed reports nothing more`(declaration: String) {
        // Check a program that uses the function beside one that shadows its name with a type.
        let prelude = parseSource(declaration).file
        let used = diagnostics("func main() { f(1) }", besidePrelude: prelude)
        let shadowed = diagnostics("struct f(var n: Int)\nfunc main() { _ = f(n: true) }", besidePrelude: prelude)
        let alone = diagnostics("func main() {}", besidePrelude: prelude)

        // The use adds no error to the prelude's own, and a type of the name is checked as any other.
        #expect(used.map(\.code) == alone.map(\.code))
        #expect(shadowed.count == alone.count + 1)
    }
}

/// What the module `name` whose one file is `source` declares beside `prelude`, and the list its errors go into.
private func declared(
    _ source: consuming String,
    named name: consuming ModuleName = .main,
    beside prelude: borrowing ExportedDeclarations = .none,
) -> (module: DeclaredModule, errors: ErrorList) {
    let types = DeclaredTypes(of: .init([parseSource(source).file], named: name), for: .host)
    return (DeclaredModule(declaring: types, beside: prelude), types.errors)
}

/// What `declared` gives a module that sees it.
private func exported(from declared: (module: DeclaredModule, errors: ErrorList)) -> ExportedDeclarations {
    FunctionChecker(of: declared.module, reporting: declared.errors).exportedDeclarations()
}
