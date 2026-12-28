import RayoIR

/// What code after a point uses: the accesses it passes, and the values it reads.
struct AccessUseState: DataflowState {
    /// The accesses that some code after the point uses.
    private(set) var accesses: LiveAccesses
    /// The values that some code after the point reads.
    private(set) var values: LivenessState

    var direction: DataflowDirection { .backward }

    /// The state at the end of `body`, which numbers its accesses below `accessCount`, after which no code uses
    /// anything.
    init(endOf body: borrowing IRBody, accessCount: borrowing Int) {
        accesses = LiveAccesses(accessCount: accessCount)
        values = LivenessState(endOf: body)
    }

    func merged(with other: borrowing AccessUseState) -> AccessUseState {
        var merged = self
        merged.accesses = accesses.merged(with: other.accesses)
        merged.values = values.merged(with: other.values)
        return merged
    }

    /// Notes each access that comes into use or goes out of it from here on, and each reference that comes to be read or
    /// no longer is.
    mutating func noteChanges() {
        accesses.noteChanges()
        values.noteChanges()
    }

    /// Takes the state across `effect`, an effect in `function`.
    mutating func apply(_ effect: consuming Effect, in function: borrowing LivenessState.Function) {
        accesses.apply(copy effect, in: ())
        values.apply(effect, in: function)
    }
}
