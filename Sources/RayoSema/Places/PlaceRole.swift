/// What a position names a place for, which chooses the words of the error for a name that names no place.
enum PlaceRole: Sendable {
    /// A place whose value an expression reads or moves, or that it lends.
    case value
    /// An assignment's target.
    case target
}
