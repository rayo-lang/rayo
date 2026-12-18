import RayoDiagnostics

/// Why a compile stopped before it could finish.
enum CompilationError: Error, Equatable {
    /// The program has errors: every error and warning the steps found, in source order.
    case rejected([Diagnostic])
    case cannotStartThread
    case cannotRead(String)
    case cannotWrite(String)
    case emissionFailed(String)
}
