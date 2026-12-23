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
        // Check the module against the prelude and enforce the requested entry point policy.
        let (local, dependency) = ModuleChecker.checkedModule(
            copy source,
            beside: copy prelude,
            for: target,
            as: copy kind,
        )
        if kind == .executable {
            local.requireMain()
        }

        // Structure IDs are still local to each module, so only the source module may define structures.
        precondition(dependency.types.declared.isEmpty, "std's prelude declares no struct")

        // Later stages take a module with no `main` as a library, even where an executable was asked for.
        let product: Product = if let main = local.main {
            .executable(main: main)
        } else {
            .library
        }

        // Keep the dependency's function IDs after the local IDs so calls resolve across modules.
        let functions = local.checkedFunctions + dependency.checkedFunctions
        let module = checkedModule(
            named: source.name,
            functions: functions,
            types: local.types,
            product: product,
        )
        return (module, (local.errors.list + dependency.errors.list).inSourceOrder)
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
