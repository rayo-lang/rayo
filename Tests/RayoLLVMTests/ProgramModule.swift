import LLVM
import RayoLoweringTestSupport
import RayoOwnership
import RayoSource
@testable import RayoLLVM

/// A program's emitter for the host, which declares in its module the runtime's functions that its code calls, made
/// as a debug or a release build makes them. The runtime itself is never linked in. Its program is compiled from
/// `main.rayo`, and code in a second file is written in `other.rayo`.
struct ProgramModule: ~Copyable {
    let target: TargetMachine
    let emitter: ModuleEmitter

    /// A program's emitter for `triple`, which names the host's processor, or for the host itself where it is nil.
    init(for build: Build, triple: String? = nil) throws(LLVMError) {
        // Make the build's machine and the program's emitter for it. Each can throw, so both come before any field is
        // set: Swift can't track a field that isn't copyable set on one path only.
        let target = if let triple {
            try TargetMachine(optimizes: build.optimizes, triple: triple)
        } else {
            try TargetMachine(optimizes: build.optimizes)
        }
        let sourcePaths = SourcePaths([.compiled: "main.rayo", cPrintingPreludeFile: "other.rayo"])
        let emitter = try ModuleEmitter(sourcePaths: sourcePaths, for: target, build: build)

        self.emitter = emitter
        self.target = target
    }

    /// Ends the program module, handing on the LLVM module it emits into.
    consuming func takeModule() -> Module {
        emitter.takeModule()
    }

    /// Ends the program module, handing on the LLVM module it emits into, with the runtime linked in.
    consuming func linkedModule() throws(LLVMError) -> Module {
        try emitter.linkedModule()
    }

    /// Emits `program` into the module, as the build does.
    func emit(_ program: borrowing OwnershipCheckedModule) {
        emitter.emit(program)
    }
}

/// Runs `body` on a new module made as `build` makes it, and keeps the module, which owns every LLVM type and value
/// read from it, alive until `body` returns.
func withProgramModule(for build: Build, _ body: (borrowing ProgramModule) throws -> Void) throws {
    let programModule = try ProgramModule(for: build)
    try withExtendedLifetime(programModule) { try body(programModule) }
}
