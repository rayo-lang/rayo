import RayoDiagnostics
import RayoSource

extension Compilation: CompilationResult where Value: CompilerOutput {
    /// Report diagnostics and deliver the requested output if compilation succeeded.
    /// The result also reports any failure to write the output file.
    consuming func finish(
        paths: borrowing SourcePaths,
        files: inout some FileSystem & ~Copyable,
    ) -> CompilerResult {
        // Collect diagnostics before attempting any output.
        var diagnostics: [Diagnostic] = []
        do {
            let output = try value(reporting: &diagnostics)
            var result = CompilerResult(warnings: diagnostics.inSourceOrder, in: paths)

            // Print the requested dump or write the object file.
            try output.deliver(to: &result, files: &files)
            return consume result
        } catch {
            // Report the failure after any warnings from earlier stages.
            return .failure(consume error, in: paths, warnings: diagnostics.inSourceOrder)
        }
    }
}
