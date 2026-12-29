import RayoCheckedModule
import RayoIR
@testable import RayoLLVM
import RayoLoweringTestSupport
import RayoOwnership
import Testing

/// Prepare an executable with the test prelude and any extra declarations the test supplies.
func executable(
    _ source: borrowing String,
    preludeAdding preludeDeclarations: borrowing String = "",
) throws -> OwnershipCheckedModule {
    // The runtime calls the program's `main`, so the source must declare one.
    let program = try ownedProgram(source, preludeAdding: preludeDeclarations)
    try #require(program.ir.product.main != nil, "the source declares no 'main'")
    return program
}

/// The module the ownership checks give for `source`, an executable where it declares a `main` and a library where it
/// doesn't. Throws where the checks find an error.
func ownedProgram(
    _ source: borrowing String,
    preludeAdding preludeDeclarations: borrowing String = "",
) throws -> OwnershipCheckedModule {
    let program = try lowered(source, seeing: cPrintingPrelude(adding: preludeDeclarations))
    let (module, diagnostics) = OwnershipChecker.check(program)
    return try #require(module, "the checks report \(diagnostics)")
}

/// The ID of the function of `program` whose qualified name is `name`, such as `main.f(_: Int)`.
func functionID(named name: borrowing String, in program: borrowing IRModule) throws -> FunctionID {
    let functions = program.functions
    let id = functions.ids.first { [name = copy name] in functions[$0].qualifiedName == name }
    return try #require(id)
}

/// The symbol the emitter gives the function of `program` whose qualified name is `name`, such as `main.f(_: Int)`.
func symbol(of name: borrowing String, in program: borrowing IRModule) throws -> String {
    Mangler.symbol(of: program.functions[try functionID(named: name, in: program)])
}
