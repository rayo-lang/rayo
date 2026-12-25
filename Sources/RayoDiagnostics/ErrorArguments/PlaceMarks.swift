/// The marks that fit a place written bare where it needs one, as an error names them: `'consume boss' or 'copy boss'`,
/// `'copy e'`, or `'consume boss', 'copy boss' or '&boss'`.
public struct PlaceMarks: Sendable, Hashable, CustomStringConvertible {
    /// The place as the source writes it, such as `boss` or `e.stats`.
    public var place: String
    /// Whether `consume` fits: the code may move the value out of the place.
    public var mayMove: Bool
    /// Whether the position accepts a shared borrow.
    public var mayLend: Bool
    /// Whether the position accepts a mutable borrow of this place.
    public var mayLendForChange: Bool

    public init(
        _ place: consuming String,
        mayMove: consuming Bool,
        mayLend: consuming Bool,
        mayLendForChange: consuming Bool = false,
    ) {
        self.place = place
        self.mayMove = mayMove
        self.mayLend = mayLend
        self.mayLendForChange = mayLendForChange
    }

    public var description: String {
        let consume = mayMove ? ["'consume \(place)'"] : []
        let lend = mayLend ? ["'&\(place)'"] : []
        let mutable = mayLendForChange ? ["'mutable \(place)'"] : []
        let marks = consume + ["'copy \(place)'"] + lend + mutable
        guard let last = marks.last, marks.count > 1 else {
            return marks.joined()
        }
        return marks.dropLast().joined(separator: ", ") + " or " + last
    }
}
