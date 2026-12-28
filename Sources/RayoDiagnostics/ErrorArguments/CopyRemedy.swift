/// What the error for a value that code can't move says to write in place of the move, after what it says went wrong.
public enum CopyRemedy: Sendable, Hashable {
    /// A `copy`, since the value's type is copyable.
    case copy
    /// Nothing, since a move-only value can't be copied either.
    case none

    /// The remedy where the error's place is what the source marks: `; write 'copy' before it to take a copy`.
    var beforeIt: String { text(marking: "it") }

    /// The remedy where the place that the source marks lies inside what the error covers: `; write 'copy' before the
    /// place to take a copy`.
    var beforePlace: String { text(marking: "the place") }

    /// The remedy as it follows an error's message, naming what the source marks as `marked`.
    private func text(marking marked: borrowing String) -> String {
        switch self {
        case .copy:
            "; write 'copy' before \(copy marked) to take a copy"
        case .none:
            ""
        }
    }
}
