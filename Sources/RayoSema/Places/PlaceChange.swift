/// How code changes a place.
enum PlaceChange: Equatable, Sendable {
    /// Stores a value in the place, as an assignment does.
    case store
    /// Lends the place for change, as a `mutable` argument does.
    case lend
    /// Lends the place for change to `ptr(to:)`, which gives its address.
    case address
}
