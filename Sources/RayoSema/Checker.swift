import RayoCheckedModule
import RayoDiagnostics
import RayoSyntax

/// Resolves names and types across the files of a module.
public enum Checker {
    /// Check every declaration before selecting the functions needed for emission.
    /// With no product specified, a top-level `main` is optional but must be a valid entry point.
    public static func check(
        _ source: borrowing ParsedModule,
        seeing prelude: borrowing ParsedModule,
        for target: borrowing Target,
        as kind: borrowing ProductKind? = nil,
    ) -> (module: CheckedModule, diagnostics: [Diagnostic]) {
        // Check the prelude whole first, which sees its own declarations and the built-ins alone.
        let preludeTypes = DeclaredTypes(of: copy prelude, for: copy target)
        let dependency = FunctionChecker(
            of: DeclaredModule(declaring: preludeTypes, as: .library),
            reporting: preludeTypes.errors,
        )
        let dependencyFunctions = dependency.checkedFunctions()
        let seen = dependency.exportedDeclarations()

        // Declare the module beside it. The module's fields and signatures may name the prelude's types.
        let moduleTypes = DeclaredTypes(of: copy source, beside: preludeTypes.types, for: copy target)
        let declared = DeclaredModule(declaring: moduleTypes, beside: seen, as: kind)

        // Check the module's bodies, which may call the prelude's functions, and look for the entry point.
        let localFunctions = FunctionChecker(of: declared, reporting: moduleTypes.errors).checkedFunctions()
        if kind == .executable {
            declared.requireMain(reporting: moduleTypes.errors)
        }

        // Later stages take a module with no `main` as a library, even where an executable was asked for.
        let product: Product = if let main = declared.main {
            .executable(main: main)
        } else {
            .library
        }

        // The dependency's functions come first, as it numbered them.
        let module = checkedModule(
            named: source.name,
            functions: dependencyFunctions + localFunctions,
            types: moduleTypes.types.table,
            product: product,
        )
        return (module, (moduleTypes.errors.list + preludeTypes.errors.list).inSourceOrder)
    }

    private static func checkedModule(
        named name: consuming ModuleName,
        functions: consuming [(declaration: FunctionDeclaration?, body: CheckedBody?)],
        types: consuming TypeTable,
        product: consuming Product,
    ) -> CheckedModule {
        // Reserve a slot even for a failed declaration so later IDs keep their meaning.
        var table = FunctionTable()
        var bodies: [FunctionID: CheckedBody] = [:]
        for (index, function) in functions.enumerated() {
            let id = function.declaration.map { table.declare($0) } ?? table.declareFailed()
            // The table numbers the functions as the checkers did, so each call reaches the function it was checked
            // against.
            precondition(id.index == index, "a checked function keeps its ID")
            bodies[id] = function.body
        }

        // Hand the resolved signatures and usable bodies to the next stage.
        return CheckedModule(name: name, types: types, functions: table, bodies: bodies, product: product)
    }
}
