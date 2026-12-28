import RayoCheckedModule
import RayoDiagnostics
import RayoIR

/// Works out once where a function's accesses are live, which gives both the conflicts under the law of exclusivity
/// and the body with the end of each access.
struct ExclusivityChecker: ~Copyable {
    private let places: PlaceTypes
    private let effects: BodyEffects
    private let accesses: BodyAccesses
    /// Where the accesses are live, with what is live in each block, nil for a block that no path reaches. The whole
    /// is nil in a body that begins no access.
    private let trace: (extents: AccessExtents, live: [AccessExtents.BlockLiveness?])?

    /// Traces the accesses of the body whose places `places` gives the types of. `effects` are the body's, and `uses`
    /// says what code after each point of the body uses.
    init(
        _ places: consuming PlaceTypes,
        effects: consuming BodyEffects,
        uses: consuming DataflowResults<AccessUseState>,
        accesses: consuming BodyAccesses,
    ) {
        // Work out where each access is live.
        trace = Self.trace(places.body, effects: copy effects, uses: uses, accessCount: accesses.capacity)

        // Keep what the conflicts are checked against.
        self.places = places
        self.effects = effects
        self.accesses = accesses
    }

    /// Where the `accessCount` accesses of `body` are live, and what is live in each block. Nil without any access.
    private static func trace(
        _ body: borrowing IRBody,
        effects: consuming BodyEffects,
        uses: consuming DataflowResults<AccessUseState>,
        accessCount: consuming Int,
    ) -> (extents: AccessExtents, live: [AccessExtents.BlockLiveness?])? {
        // A body that begins no access has nothing to trace.
        guard accessCount > 0 else {
            return nil
        }

        // Find what is live between the effects of each block.
        let extents = AccessExtents(copy body, effects: effects, uses: uses, accessCount: accessCount)
        return (extents, extents.live())
    }

    /// The conflicts between the body's accesses.
    func conflicts() -> [Diagnostic] {
        // A body that begins no access has none that a change could conflict with.
        guard let trace else {
            return []
        }

        // Check each block that a path reaches; one that none reaches runs no access.
        var conflicts = AccessConflicts(places: places, accesses: accesses)
        var errors = Array(repeating: [] as [Diagnostic], count: trace.live.count)
        for block in trace.extents.blocks {
            guard let live = trace.live[block.index] else {
                preconditionFailure("a path that reaches a block reaches it in every analysis")
            }
            errors[block.index] = conflicts.errors(at: effects[block].all, live: live)
        }

        // Report them in the order of the blocks, one for each use that several blocks make.
        return errors.joined().joinedByUse()
    }

    /// The body with the end of each access written in after the last point on each path where it is held.
    func bodyWithEnds() -> IRBody {
        // A body that begins no access has none to end.
        guard let trace else {
            return places.body
        }

        // Each access ends after the last point where it is held.
        return AccessEnds.written(into: places.body, held: trace.extents.held(given: trace.live))
    }
}
