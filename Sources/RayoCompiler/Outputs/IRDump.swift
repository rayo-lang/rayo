import RayoIR

/// The IR requested for printing after ownership checks pass.
struct IRDump: CompilerOutput {
    let module: IRModule

    func deliver(
        to result: inout CompilerResult,
        files: inout some FileSystem & ~Copyable,
    ) {
        result.standardOutput = IRPrinter.text(of: module)
    }
}
