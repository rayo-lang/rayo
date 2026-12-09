public import RayoDiagnostics

/// The diagnostics of a test's source that the parser or the checker rejected.
public struct RejectedSource: Error {
    public let diagnostics: [Diagnostic]
}
