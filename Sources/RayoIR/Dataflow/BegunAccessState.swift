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

    /// Takes the state back to just before `effects`, those of one statement, where `entry` is the state on entry to
    /// its block. One statement begins each access, so before it the access is begun only where `entry` says.
    public mutating func restore(_ effects: borrowing ArraySlice<Effect>, from entry: borrowing BegunAccessState) {
        for case .begin(let id, _) in copy effects where !entry.accesses.contains(id) {
            accesses.remove(id)
        }
    }

    public mutating func apply(_ effect: consuming Effect, in function: borrowing Void) {
        if case .begin(let id, _) = effect {
            accesses.insert(id)
        }
    }
}
