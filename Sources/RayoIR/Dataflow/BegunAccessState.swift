/// The accesses that every path to a point of a function has begun. Nothing there may use or end any other.
public struct BegunAccessState: DataflowState {
    public private(set) var accesses: AccessSet

    public var direction: DataflowDirection { .forward }

    /// The state on entry to a function that numbers its accesses below `accessCount`, before any path begins one.
    public init(accessCount: borrowing Int) {
        accesses = AccessSet(count: accessCount)
    }

    public func merged(with other: borrowing BegunAccessState) -> BegunAccessState {
        var merged = self
        merged.accesses = accesses.intersection(other.accesses)
        return merged
    }

    /// Takes the state back to just before `effects`, those of one statement. No other statement begins the accesses
    /// it begins, so the path that first reaches it has begun none of them.
    public mutating func undo(_ effects: borrowing ArraySlice<Effect>) {
        for case .begin(let id, _) in copy effects {
            accesses.remove(id)
        }
    }

    public mutating func apply(_ effect: consuming Effect, in function: borrowing Void) {
        if case .begin(let id, _) = effect {
            accesses.insert(id)
        }
    }
}
