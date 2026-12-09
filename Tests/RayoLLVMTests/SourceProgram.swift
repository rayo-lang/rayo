import RayoCheckedProgram
import RayoIR
@testable import RayoLLVM
import RayoLoweringTestSupport
import RayoOwnership
import Testing

/// The executable the compiler's stages give the emitter for `source`, beside a prelude whose prints call C functions
/// the test support defines, with `preludeDeclarations` added to it. A panic in the program's own code names
/// `main.rayo`, and one in `preludeDeclarations` names `other.rayo`.
func executable(_ source: String, preludeAdding preludeDeclarations: String = "") throws -> IRExecutable {
    try executable(ownedProgram(source, preludeAdding: preludeDeclarations))
}

/// The IR the ownership checks give for `source`, which `executable(_:preludeAdding:)` hands on to the emitter. The
/// test fails where the checks find an error, since they drop the body of the function they find it in.
func ownedProgram(_ source: String, preludeAdding preludeDeclarations: String = "") throws -> IRProgram {
    let lowered = try lowered(source, seeing: cPrintingPrelude(adding: preludeDeclarations))
    let (owned, errors) = OwnershipChecker.check(lowered)
    try #require(errors.isEmpty, "the ownership checks found errors: \(errors)")
    try #require(owned.bodies.keys == lowered.bodies.keys)
    return owned
}

/// The executable that `program`, the ownership checks' IR, makes once it passes the IR's checks there, as the
/// compiler's stages make it. The test fails where `program` has no `main`.
func executable(_ program: IRProgram) throws -> IRExecutable {
    if let violation = IRVerifier.verify(program, from: .ownership) { throw violation }
    return try #require(IRExecutable(program))
}

/// The ID of the function of `program` whose qualified name is `name`, such as `main.f(_: Int)`.
func functionID(named name: String, in program: IRProgram) throws -> FunctionID {
    let id = program.functions.ids.first { program.functions[$0].qualifiedName == name }
    return try #require(id)
}

/// The symbol the emitter gives the function of `program` whose qualified name is `name`, such as `main.f(_: Int)`.
func symbol(of name: String, in program: IRProgram) throws -> String {
    Mangler.symbol(of: program.functions[try functionID(named: name, in: program)])
}
