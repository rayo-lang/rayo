import RayoCheckedModule
import RayoDiagnostics
import RayoIR

/// Works out where a function's accesses are live, once for both what follows from it: the conflicts under the law of
/// exclusivity, and the body with the end of each access.
struct ExclusivityChecker {
    private let places: PlaceTypes
    private let effects: BodyEffects
    private let accesses: BodyAccesses
    /// Nil in a body that begins no access.
    private let extents: AccessExtents?
    /// The accesses live in each block, nil for a block that no path reaches. Empty in a body that begins no access.
    private let live: [AccessExtents.BlockLiveness?]

    /// Traces the accesses of the body whose places `places` gives the types of. `effects` are the body's, and `uses`
    /// says what code after each point of the body uses.
    init(
        _ places: consuming PlaceTypes,
        effects: consuming BodyEffects,
        uses: consuming DataflowResults<AccessUseState>,
        accesses: consuming BodyAccesses,
    ) {
        // Work out where each access is live, at each point of each block and after each of its effects.
        if accesses.capacity > 0 {
            let extents = AccessExtents(
                places.body,
                effects: copy effects,
                uses: uses,
                accessCount: accesses.capacity,
            )
            live = places.body.blocks.indices.map { extents.live(in: BlockID(index: $0)) }
            self.extents = extents
        } else {
            live = []
            extents = nil
        }

        // Keep what the conflicts are checked against.
        self.places = places
        self.effects = effects
        self.accesses = accesses
    }

    /// The conflicts between the body's accesses.
    func conflicts() -> [Diagnostic] {
        // Check each block that a path reaches; one that none reaches runs no access.
        var conflicts = AccessConflicts(places: places, accesses: accesses)
        for (index, blockLive) in live.enumerated() {
            guard let blockLive else {
                continue
            }
            conflicts.check(effects[BlockID(index: index)].all, liveAfter: blockLive.afterEffects)
        }
        return conflicts.errors
    }

    /// The body with the end of each access written in after the last point on each path where it is held.
    func bodyWithEnds() -> IRBody {
        // A body that begins no access has none to end.
        guard let extents else {
            return places.body
        }
        return AccessEnds.written(into: places.body, held: extents.held(given: live))
    }
}
