import RayoDiagnostics
import RayoSource

/// Thrown where a `static if`'s condition can't be tested against a target.
enum StaticConditionError: Error {
    /// The condition failed to parse, which the parser reported.
    case unparsed
    /// The condition is none that a target can be tested against, which `code` reports at `range`.
    case untestable(ErrorCode, at: SourceLocation)

    /// Reports the error to `errors`, unless the parser reported it already.
    func report(to errors: some ErrorReporter) {
        guard case .untestable(let code, let range) = self else { return }
        errors.report(code, at: range)
    }
}
