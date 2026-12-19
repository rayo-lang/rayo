import RayoIR

/// Checking uses IR for ownership analysis and reports only diagnostics.
extension IRModule: CompilerOutput {
    func deliver(
        to result: inout CompilerResult,
        files: inout some FileSystem & ~Copyable,
    ) {}
}
