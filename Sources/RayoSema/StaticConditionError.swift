import RayoDiagnostics
import RayoSource

/// Thrown where a `static if`'s condition can't be tested against a target, with the error and where it lies.
struct StaticConditionError: Error {
    let code: ErrorCode
    let range: SourceRange
}
