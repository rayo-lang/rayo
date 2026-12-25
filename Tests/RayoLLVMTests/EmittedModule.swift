import LLVM
@testable import RayoLLVM
import RayoOwnership
import Testing

/// Emits `program` into a new module for the host, as `build` does, and runs `checks` on the module.
func withEmitted(
    _ program: borrowing OwnershipCheckedModule,
    in build: borrowing Build = .debug,
    _ checks: borrowing (borrowing Module) throws -> Void,
) throws {
    try withProgramModule(for: build) { [program = copy program] programModule in
        programModule.emit(program)
        try checks(programModule.emitter.module)
    }
}

/// The function of `module` that `name` names: by its symbol, by an alias of it, or by the qualified name its symbol
/// demangles to, such as `main.f(_: Int)`.
func function(named name: String, in module: borrowing Module) throws -> Function {
    if let function = module.function(named: name) { return function }
    if let alias = module.alias(named: name) { return alias.aliasee }
    let demangled = module.functions.first { Demangler.qualifiedName(of: $0.name) == name }
    return try #require(demangled)
}

/// The instructions of `function` that `opcode` names, in the order its blocks hold them.
func instructions(_ opcode: Opcode, in function: Function) -> [Instruction] {
    function.blocks.flatMap(\.instructions).filter { $0.opcode == opcode }
}
