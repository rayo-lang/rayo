import LLVM
import RayoIR
@testable import RayoLLVM
import Testing

/// Emits `executable` into a new module for the host, as `build` does, and runs `checks` on the module.
func withEmitted(
    _ executable: IRExecutable, in build: Build = .debug, _ checks: (borrowing Module) throws -> Void,
) throws {
    try withProgramModule(for: build) { programModule in
        programModule.emit(executable)
        try checks(programModule.emitter.module)
    }
}

/// The function of `module` that `name` names: by its symbol, by an alias of it, or by the qualified name its symbol
/// demangles to, such as `main.f(_: Int)`.
func function(named name: String, in module: borrowing Module) throws -> Function {
    let found = module.function(named: name) ?? module.alias(named: name)?.aliasee
        ?? module.functions.first { Demangler.qualifiedName(of: $0.name) == name }
    return try #require(found)
}

/// The instructions of `function` that `opcode` names, in the order its blocks hold them.
func instructions(_ opcode: Opcode, in function: Function) -> [Instruction] {
    function.blocks.flatMap(\.instructions).filter { $0.opcode == opcode }
}
