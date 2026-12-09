internal import RayoSource

/// A condition on a law's inputs under which a run of the law fails as `reason` says, where the source makes the
/// operation that fails.
struct Check: Sendable {
    var reason: CheckReason
    var range: SourceRange
    var condition: Term
}
