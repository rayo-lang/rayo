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
) throws -> BuildProduct {
    .executable(try ownedProgram(source, preludeAdding: preludeDeclarations))
}

/// The IR the ownership checks give for `source`, which `executable(_:preludeAdding:)` hands on to the emitter. The
/// test fails where the checks find an error, since they drop the body of the function they find it in.
func ownedProgram(
    _ source: borrowing String,
    preludeAdding preludeDeclarations: borrowing String = "",
) throws -> IRModule {
    // Check and lower the source beside the prelude its code prints through.
    let lowered = try lowered(source, seeing: cPrintingPrelude(adding: preludeDeclarations))

    // Every function must keep its body.
    let (owned, errors) = OwnershipChecker.check(lowered)
    try #require(errors.isEmpty, "the ownership checks found errors: \(errors)")
    try #require(owned.bodies.keys == lowered.bodies.keys)
    return owned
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
