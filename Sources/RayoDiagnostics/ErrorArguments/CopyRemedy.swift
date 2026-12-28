/// How code can still use a value that can't move out of its place, which an error about the move ends with.
public enum CopyRemedy: Sendable, Hashable {
    /// A `copy` before the place, since the value's type is copyable.
    case copy
    /// A `copy` of the place once the value around it has a name, since `copy` takes only a place that the source
    /// names.
    case copyFromName
    /// Nothing, since a move-only value can't be copied either.
    case none

    /// The remedy where the error's place is what the source marks: `; write 'copy' before it to take a copy`.
    var beforeIt: String {
        switch self {
        case .copy:
            "; write 'copy' before it to take a copy"
        case .copyFromName:
            "; give the value it lies in a name first, and copy it from there"
        case .none:
            ""
        }
    }

    /// The remedy where the place that the source marks lies inside what the error covers: `; write 'copy' before the
    /// place to take a copy`.
    var beforePlace: String {
        switch self {
        case .copy:
            "; write 'copy' before the place to take a copy"
        case .copyFromName:
            "; give the place a name first, and copy the value from there"
        case .none:
            ""
        }
    }
}
