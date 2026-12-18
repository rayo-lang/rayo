import RayoDiagnostics

/// The exit code, diagnostics and text produced by one compilation.
public struct CompilerResult: Equatable, Sendable {
    public var exitCode: Int32
    /// The program's errors and warnings, followed by any failure that stopped the compiler.
    public var errors: String
    /// The errors and warnings found in the program, which `errors` also shows.
    public var diagnostics: [Diagnostic]
    /// The requested program dump, or an empty string when there is no dump.
    public var standardOutput: String

    public init(exitCode: Int32, errors: String, diagnostics: [Diagnostic] = [], standardOutput: String = "") {
        self.exitCode = exitCode
        self.errors = errors
        self.diagnostics = diagnostics
        self.standardOutput = standardOutput
    }

    init(warnings: consuming [Diagnostic], in path: borrowing String) {
        self.init(exitCode: 0, errors: Self.shown(warnings, in: path), diagnostics: consume warnings)
    }

    static func failure(
        _ error: consuming CompilationError, in path: borrowing String, warnings: consuming [Diagnostic] = [],
    ) -> CompilerResult {
        // Source errors already have locations. Other failures need a compiler message.
        let message: String
        switch consume error {
        case .rejected(let diagnostics):
            return CompilerResult(exitCode: 1, errors: shown(diagnostics, in: path), diagnostics: consume diagnostics)
        case .cannotStartThread: message = "can't start a thread to compile on"
        case .cannotRead: message = "can't read '\(path)'"
        case .cannotWrite(let file): message = "can't write '\(file)'"
        case .emissionFailed(let reason): message = "internal error: \(reason)"
        }

        // Keep earlier warnings visible when emission or file access fails.
        return CompilerResult(exitCode: 1, errors: shown(warnings, in: path) + "rayoc: \(message)\n",
                              diagnostics: consume warnings)
    }

    private static func shown(_ diagnostics: borrowing [Diagnostic], in path: borrowing String) -> String {
        let paths = Compiler.sourcePaths(compiling: path)
        return diagnostics.flatMap { $0.lines(in: paths) }.map { "\($0)\n" }.joined()
    }
}
