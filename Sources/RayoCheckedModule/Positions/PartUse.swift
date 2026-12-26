/// How a statement that names parts of its subject, such as a `for` loop or a `when`, takes each part from where it
/// lies.
public enum PartUse: Hashable, Sendable {
    /// Moves the part out of the subject, which the statement owns, so that the name owns it.
    case move
    /// Refers to the part to read it, so that the subject keeps it.
    case borrow
    /// Refers to the part to change it in place, so that the subject keeps what the name leaves there.
    case lendForChange

    /// The use of the place that the part lies in.
    public var placeUse: PlaceUse {
        switch self {
        case .move:
            .move
        case .borrow:
            .borrow
        case .lendForChange:
            .lendForChange
        }
    }
}
