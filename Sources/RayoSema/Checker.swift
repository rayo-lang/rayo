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
        // Lay out the prelude's types first, since the module's fields and signatures may name them.
        let preludeTypes = DeclaredTypes(of: copy prelude, for: copy target)
        let moduleTypes = DeclaredTypes(of: copy source, beside: preludeTypes.types, for: copy target)

        // Declare the module before the prelude, whose functions take their IDs after the module's own.
        let declared = DeclaredModule(declaring: moduleTypes, as: kind)
        let declaredPrelude = DeclaredModule(
            declaring: preludeTypes,
            numberingFunctionsFrom: declared.nextFunctionIndex,
            as: .library,
        )

        // Check the prelude's bodies, which see its own declarations and the built-ins alone.
        let dependency = FunctionChecker(of: declaredPrelude, beside: .none, reporting: preludeTypes.errors)
        let dependencyFunctions = dependency.checkedFunctions()

        // Check the module's bodies, which may call the prelude's functions, and look for the entry point.
        let local = FunctionChecker(
            of: declared,
            beside: dependency.exportedDeclarations(),
            reporting: moduleTypes.errors,
        )
        let localFunctions = local.checkedFunctions()
        if kind == .executable {
            declared.requireMain(reporting: moduleTypes.errors)
        }

        // Later stages take a module with no `main` as a library, even where an executable was asked for.
        let product: Product = if let main = declared.main {
            .executable(main: main)
        } else {
            .library
        }

        // Keep the dependency's function IDs after the local IDs so calls resolve across modules.
        let module = checkedModule(
            named: source.name,
            functions: localFunctions + dependencyFunctions,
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
