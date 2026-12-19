/// How a successful stage result reaches the command line.
protocol CompilerOutput {
    func deliver(
        to result: inout CompilerResult,
        files: inout some FileSystem & ~Copyable,
    ) throws(CompilationError)
}
