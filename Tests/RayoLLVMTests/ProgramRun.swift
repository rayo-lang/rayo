import LLVM
import RayoIR
@testable import RayoLLVM

/// Emits the program `source` writes, as `build` does, and runs it in this process: what it printed, and the panic
/// that ended it, if one did. A panic in the program's own code names the file `main.rayo`.
func run(_ source: String, in build: Build = .debug) throws -> InProcessJIT.Run {
    try run(executable(source), in: build)
}

/// Emits `executable`, as `build` does, and runs it in this process, as `run(_:in:)` runs a program's source.
func run(_ executable: IRExecutable, in build: Build = .debug) throws -> InProcessJIT.Run {
    try jit(executable, in: build, exporting: [RuntimeFunction.main.symbol]).runMain()
}

/// Emits the program `source` writes, as `build` does, and runs it in this process, on a thread of its own: what it
/// printed and the panic that ended it, as `run(_:in:)` gives them, and the bytes of the thread's stack the run used.
func runMeasuringStack(_ source: String, in build: Build) throws -> (run: InProcessJIT.Run, stackBytes: Int) {
    try jit(executable(source), in: build, exporting: [RuntimeFunction.main.symbol]).runMainMeasuringStack()
}

/// Emits `executable`, as `build` does, and readies it to run in this process, exporting the functions whose symbols
/// `exported` holds, where a build would export only the program's entry point.
func jit(_ executable: IRExecutable, in build: Build, exporting exported: Set<String>) throws -> InProcessJIT {
    let program = try ProgramModule(for: build)
    program.emit(executable)
    try LLVMEmitter.ready(program.emitter.module, for: program.target, exporting: exported)
    return try InProcessJIT(running: program.takeModule())
}
