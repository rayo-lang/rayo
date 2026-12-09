internal import RayoIR

/// What the paths that reach a point of a function hold there: the condition under which a run takes one of them,
/// the value of each local, and the place each begun access reaches.
struct PathState: Sendable {
    /// The condition on the law's inputs under which a run reaches the point: the branches it took, the assumptions it
    /// made, and the checks it passed, each of which would otherwise have ended it in a panic.
    var condition: Term
    /// Each local's value, by its index; nil where the local holds none.
    var locals: [SymbolicValue?]
    var accesses: [AccessID: ResolvedPlace]
}

extension SMTScript {
    /// The state of the point that each of `states` reaches: a run reaches it where it takes any of their paths, and
    /// each local holds the value of the path the run took.
    mutating func merge(_ states: [PathState]) -> PathState {
        var merged = states[0]
        for state in states.dropFirst() {
            merged.locals = zip(merged.locals, state.locals).map { merge($1, under: state.condition, into: $0) }
            merged.accesses.merge(state.accesses) { kept, _ in kept }
            merged.condition = or([merged.condition, state.condition])
        }
        return merged
    }

    /// The value a local holds after a join, where it holds `value` on a path taken under `condition` and `merged` on
    /// the paths merged before. A path on which the local holds no value never reads it, so the other's stands.
    private mutating func merge(
        _ value: SymbolicValue?, under condition: Term, into merged: SymbolicValue?,
    ) -> SymbolicValue? {
        guard let value else { return merged }
        guard let merged else { return value }
        return choose(condition, value, merged)
    }
}
