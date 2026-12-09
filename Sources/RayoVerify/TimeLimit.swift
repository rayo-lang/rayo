/// How long the solver may take over one check.
public enum TimeLimit: Sendable, Equatable {
    /// At most this many seconds, after which the check is left undecided.
    case seconds(Int)
    /// As long as the check needs. A check on machine integers always has an answer, so the solver gives one in the
    /// end, however long that takes.
    case unlimited

    /// The seconds the limit allows, or nil where it allows as long as a check needs.
    public var seconds: Int? {
        switch self {
        case .seconds(let seconds): seconds
        case .unlimited: nil
        }
    }
}
