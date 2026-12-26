import RayoDiagnostics
import RayoSource

/// The exit code, diagnostics and text produced by one compilation.
public struct CompilerResult: Equatable, Sendable {
    public var exitCode: Int32
    /// Formatted diagnostics followed by any startup or file access failure.
    public var errors: String
    /// Source diagnostics and compiler failures in reporting order.
    public var diagnostics: [Diagnostic]
    /// The requested module dump, or an empty string when there is no dump.
    public var standardOutput: String

    public init(
        exitCode: Int32,
        errors: String,
        diagnostics: [Diagnostic] = [],
        standardOutput: String = "",
    ) {
        self.exitCode = exitCode
        self.errors = errors
        self.diagnostics = diagnostics
        self.standardOutput = standardOutput
    }

    init(warnings: consuming [Diagnostic], in paths: borrowing SourcePaths) {
        self.init(exitCode: 0, errors: Self.shown(warnings, in: paths), diagnostics: consume warnings)
    }

    static func failure(
        _ error: consuming CompilationError,
        in paths: borrowing SourcePaths,
        warnings: consuming [Diagnostic] = [],
    ) -> CompilerResult {
        // Use the collected diagnostics for a rejected result and describe other failures by operation.
        let message: String
        switch consume error {
        case .rejected(let diagnostics):
            return CompilerResult(exitCode: 1, errors: shown(diagnostics, in: paths), diagnostics: consume diagnostics)
        case .cannotStartCompilation:
            message = "can't start compilation"
        case .cannotRead(let path):
            message = "can't read '\(path)'"
        case .cannotWrite(let file):
            message = "can't write '\(file)'"
        case .outputIsSource(let output, let source):
            message = "can't write '\(output)' over the source file '\(source)'"
        }

        // Show earlier warnings before the failure message.
        return CompilerResult(
            exitCode: 1,
            errors: shown(warnings, in: paths) + "rayoc: \(message)\n",
            diagnostics: consume warnings,
        )
    }

    private static func shown(_ diagnostics: borrowing [Diagnostic], in paths: borrowing SourcePaths) -> String {
        diagnostics.flatMap { $0.lines(in: paths) }.map { "\($0)\n" }.joined()
    }
}
