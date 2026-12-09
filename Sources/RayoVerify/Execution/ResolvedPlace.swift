internal import RayoCheckedProgram

/// A place as a path found it: a local, and the steps into it, with each index a local held taken as the term it held
/// then. An access finds its place once, where it begins, so a later change to the index leaves the access's place as
/// it was.
struct ResolvedPlace: Hashable, Sendable {
    var local: LocalID
    var steps: [ResolvedStep]
}

/// A step into a part of a value, as a path found it.
enum ResolvedStep: Hashable, Sendable {
    /// Into a struct's field or an array's element, at a position the IR writes.
    case part(Int)
    /// Into an array's element, at the index a term gives.
    case element(Term)
}
