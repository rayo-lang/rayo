import RayoDiagnostics
import RayoSource

/// What a check reports, and what it knows of each function body, which an error may taint. Every body of a module
/// reports into one list, also one checked while another is, for a call that needs its result type.
final class ErrorList {
    private(set) var list: [Diagnostic] = []
    /// What the check knows of each function body, whose taints include each error reported here that leaves a body
    /// without a meaning.
    let bodies = FunctionBodies()

    /// Reports `code` at `range`. An error taints the body being checked; a warning flags code that still has a
    /// meaning, so it taints nothing.
    func report(_ code: consuming ErrorCode, at range: consuming SourceLocation) {
        // Add it to the list.
        let isError = code.severity == .error
        list.append(Diagnostic(code, at: range))

        // Taint the body for an error.
        if isError {
            bodies.taint()
        }
    }

    /// Reports `code` at `range`, an error in code the checker still gives a meaning, such as a value no code uses,
    /// which it drops as `_ =` would. The body keeps its meaning, so it isn't tainted, and the stages after checking
    /// still report the errors they find in it.
    func reportKeepingMeaning(_ code: consuming ErrorCode, at range: consuming SourceLocation) {
        list.append(Diagnostic(code, at: range))
    }
}
