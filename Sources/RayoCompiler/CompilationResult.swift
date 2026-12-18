import RayoDiagnostics
import RayoSource

/// Each command can stop at a different stage. Only accepted results reach the command line.
protocol CompilationResult: ~Copyable {
    associatedtype Value: CompilerOutput

    consuming func accepted(reporting errors: inout [Diagnostic]) throws(CompilationError) -> Value
}

extension Compilation: CompilationResult where Value: CompilerOutput {}

extension CompilationResult where Self: ~Copyable {
    /// A failed compilation produces diagnostics only.
    consuming func finish(
        paths: borrowing SourcePaths, files: inout some FileSystem & ~Copyable,
    ) -> CompilerResult {
        // Collect diagnostics before attempting any output.
        var diagnostics: [Diagnostic] = []
        do {
            let output = try accepted(reporting: &diagnostics)
            var result = CompilerResult(warnings: diagnostics.inSourceOrder, in: paths)

            // Print the requested dump or write the object file.
            try output.deliver(to: &result, paths: paths, files: &files)
            return consume result
        } catch {
            // Report the failure after any warnings from earlier stages.
            return .failure(consume error, in: paths, warnings: diagnostics.inSourceOrder)
        }
    }
}
