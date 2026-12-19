import RayoCheckedModule

extension CheckedModule: CompilerOutput {
    func deliver(
        to result: inout CompilerResult,
        files: inout some FileSystem & ~Copyable,
    ) {
        result.standardOutput = CheckedPrinter.text(of: self)
    }
}
