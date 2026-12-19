import RayoIR

/// The IR requested for printing after ownership checks pass.
struct IRDump: CompilerOutput {
    let program: IRProgram

    func deliver(
        to result: inout CompilerResult, sourcePath: borrowing String, files: inout some FileSystem & ~Copyable,
    ) {
        result.standardOutput = IRPrinter.text(of: program)
    }
}
