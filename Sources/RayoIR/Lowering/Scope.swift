import RayoCheckedModule
import RayoSource

/// Code whose end ends what it holds: a block of statements, or code that keeps the subject of a match or a loop.
struct Scope {
    /// What the scope holds so far, in the order it came to hold it.
    var held: [HeldValue] = []
}

/// What a scope holds until a path leaves it. A path that leaves uses it once more, the last held first.
enum HeldValue {
    /// The subject of a match or a loop, a place that nothing may change or move until then. The source writes it at
    /// the range.
    case place(Place, at: SourceLocation)
    /// What a loop has left in the array it owns, which the source writes at the range. It is dropped then.
    case remaining(RemainingElements, at: SourceLocation)

    /// The hidden local that holds the subject, or the address of the place it is.
    var subject: LocalID {
        switch self {
        case .place(let place, _):
            place.root.holder
        case .remaining(let elements, _):
            elements.array
        }
    }
}
