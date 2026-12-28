/// The marks that fit a place written bare where it needs one, as an error names them: `'consume boss' or 'copy boss'`,
/// `'copy e'`, or `'consume boss', 'copy boss' or '&boss'`.
public struct PlaceMarks: Sendable, Hashable, CustomStringConvertible {
    /// The place as the source writes it, such as `boss` or `e.stats`.
    public var place: String
    /// Whether `consume` fits: the code may move the value out of the place.
    public var mayMove: Bool
    /// Whether `copy` fits: the value's type is copyable.
    public var mayCopy: Bool
    /// Whether the position accepts a shared borrow.
    public var mayLend: Bool
    /// Whether the position accepts a mutable borrow of this place.
    public var mayLendForChange: Bool

    public init(
        _ place: consuming String,
        mayMove: consuming Bool,
        mayCopy: consuming Bool = true,
        mayLend: consuming Bool,
        mayLendForChange: consuming Bool = false,
    ) {
        self.place = place
        self.mayMove = mayMove
        self.mayCopy = mayCopy
        self.mayLend = mayLend
        self.mayLendForChange = mayLendForChange
    }

    /// Whether no mark fits the place.
    public var isEmpty: Bool { !mayMove && !mayCopy && !mayLend && !mayLendForChange }

    /// The marks that fit, then a `&` that takes another change beside it, as in `'copy boss', or '&boss'`.
    var orReference: String {
        let reference = "'&\(place)'"
        return isEmpty ? reference : "\(self), or \(reference)"
    }

    public var description: String {
        let consume = mayMove ? ["'consume \(place)'"] : []
        let copy = mayCopy ? ["'copy \(place)'"] : []
        let lend = mayLend ? ["'&\(place)'"] : []
        let mutable = mayLendForChange ? ["'mutable \(place)'"] : []
        let marks = consume + copy + lend + mutable
        guard let last = marks.last, marks.count > 1 else {
            return marks.joined()
        }
        return marks.dropLast().joined(separator: ", ") + " or " + last
    }
}
