import RayoCheckedModule
import RayoSource

/// Code whose end ends what it holds: a block of statements, or a full statement, which ends its temporaries.
struct Scope {
    enum Kind {
        /// Statements whose locals end after the last of them, or code that keeps the subject of a match or a loop.
        case block
        /// A statement, or a part of one that ends its own temporaries, such as an `if`'s condition, or the expression
        /// that a block ends in, whose temporaries end with the block's locals.
        case statement
    }

    var kind: Kind
    /// The block that the scope begins in, which every path through the scope has run.
    let start: BlockID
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
    /// A value that the scope owns, which is destroyed then where nothing took it.
    case owned(Destruction)

    /// The hidden local that holds a statement's subject, or the address of the place it is; nil for a value that the
    /// scope only destroys.
    var subject: LocalID? {
        switch self {
        case .place(let place, _):
            place.root.holder
        case .remaining(let elements, _):
            elements.array
        case .owned:
            nil
        }
    }

    /// The place whose value is destroyed where nothing took it; nil for what outlives the scope, and for the elements
    /// that a loop has left, which have no names.
    var destroyedPlace: Place? {
        switch self {
        case .owned(let destruction):
            destruction.place
        case .place,
            .remaining:
            nil
        }
    }
}
