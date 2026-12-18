import RayoDiagnostics

/// Each command can stop at a different stage. Only accepted results reach the command line.
protocol CompilationResult: ~Copyable {
    associatedtype Value: CompilerOutput

    consuming func accepted(reporting errors: inout [Diagnostic]) throws(CompilationError) -> Value
}

extension Compilation: CompilationResult where Value: CompilerOutput {}

extension CompilationResult where Self: ~Copyable {
    /// Report diagnostics before printing a dump or writing an object file. A failed stage produces neither.
    consuming func finish(
        sourcePath: borrowing String, files: inout some FileSystem & ~Copyable,
    ) -> CompilerResult {
        var diagnostics: [Diagnostic] = []
        do {
            let output = try accepted(reporting: &diagnostics)
            var result = CompilerResult(warnings: diagnostics.inSourceOrder, in: sourcePath)
            try output.deliver(to: &result, sourcePath: sourcePath, files: &files)
            return consume result
        } catch {
            return .failure(consume error, in: sourcePath, warnings: diagnostics.inSourceOrder)
        }
    }
}
