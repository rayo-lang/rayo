import RayoDiagnostics

/// A failure that prevents the compiler from delivering the requested output.
enum CompilationError: Error, Equatable {
    /// All diagnostics collected before the compiler rejected the result.
    case rejected([Diagnostic])
    case cannotStartCompilation
    case cannotRead(String)
    case cannotWrite(String)
    /// The output path leads to one of the source files, which writing it would destroy.
    case outputIsSource(output: String, source: String)
}
