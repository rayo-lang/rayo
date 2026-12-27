import RayoDiagnostics
import RayoSource

/// The errors of one body, which it adds to its module's as they are reported, and whether they leave the body tainted,
/// and so out of the checked program.
///
/// A body is tainted when checking it reports an error that leaves it without a meaning, such as a name that names
/// nothing, holds a statement that failed to parse, or reaches a declaration that failed, whose error was reported
/// there. An error the checker still gives a meaning, such as a value no code uses, taints nothing, so the stages
/// after checking report their errors in the body too. A tainted body may report no error of its own, so its taint is
/// recorded as it is checked.
final class BodyErrors: ErrorReporter {
    private let moduleErrors: ErrorList
    /// Whether the body is tainted, as far as it has been checked.
    private(set) var isTainted = false
    /// How many errors and warnings the body has reported.
    private(set) var count = 0

    /// The errors of a body not checked yet, which go into `moduleErrors`.
    init(reportingTo moduleErrors: consuming ErrorList) {
        self.moduleErrors = moduleErrors
    }

    /// Reports `code` at `range`. An error taints the body; a warning flags code that still has a meaning, so it taints
    /// nothing.
    func report(_ code: consuming ErrorCode, at range: consuming SourceLocation) {
        // Taint the body for an error.
        if code.severity == .error {
            isTainted = true
        }

        // Add it to the module's list.
        reportKeepingMeaning(code, at: range)
    }

    /// Reports `code` at `range`, an error in code the checker still gives a meaning, such as a value no code uses,
    /// which it drops as `_ =` would. The body keeps its meaning, so it isn't tainted, and the stages after checking
    /// still report the errors they find in it.
    func reportKeepingMeaning(_ code: consuming ErrorCode, at range: consuming SourceLocation) {
        count += 1
        moduleErrors.report(code, at: range)
    }

    /// Taints the body for what was reported elsewhere, such as a declaration that failed.
    func taint() {
        isTainted = true
    }
}
