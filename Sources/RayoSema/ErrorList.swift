import RayoDiagnostics
import RayoSource

/// The errors and warnings that a check of a module reports, its declarations' and its bodies' among them.
final class ErrorList: ErrorReporter {
    private(set) var list: [Diagnostic] = []

    func report(_ code: consuming ErrorCode, at range: consuming SourceLocation) {
        report(code, at: range, notes: [])
    }

    /// Reports `code` at `range`, with `notes` on the other places that explain it.
    func report(_ code: consuming ErrorCode, at range: consuming SourceLocation, notes: consuming [Diagnostic.Note]) {
        list.append(Diagnostic(code, at: range, notes: notes))
    }
}
