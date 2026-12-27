import RayoDiagnostics
import RayoSource

/// The errors and warnings that a check of a module reports, its declarations' and its bodies' among them.
final class ErrorList: ErrorReporter {
    private(set) var list: [Diagnostic] = []

    func report(_ code: consuming ErrorCode, at range: consuming SourceLocation) {
        list.append(Diagnostic(code, at: range))
    }
}
