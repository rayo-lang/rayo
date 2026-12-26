import RayoCheckedModule
import RayoIR

/// What the locals that one reference may lead to hold at a point, where a branch gave the reference its place. Each
/// state holds only of the paths it names, so what another branch does with a local leaves it as it is.
struct FoundLocals: Equatable {
    /// What the local of each place holds, by the access that found the place, on the paths on which that access did.
    private(set) var reached: [AccessID: LocalState]
    /// What each local that some branch gives up a value of holds, on the paths on which the reference leads elsewhere.
    private var passedOver: [LocalID: LocalState]

    init(reached: consuming [AccessID: LocalState], passedOver: consuming [LocalID: LocalState]) {
        self.reached = reached
        self.passedOver = passedOver
    }

    /// What the locals hold where a path on which they hold `self` meets one on which they hold `other`.
    func merged(with other: borrowing FoundLocals) -> FoundLocals {
        FoundLocals(
            reached: reached.merging(other.reached) { $0.joined(with: $1) },
            passedOver: passedOver.merging(other.passedOver) { $0.joined(with: $1) },
        )
    }

    /// Makes `change` to what `local` holds, wherever the reference leads.
    mutating func change(
        _ local: consuming LocalID,
        in accesses: borrowing BodyAccesses,
        _ change: borrowing (inout LocalState) -> Void,
    ) {
        // Change it on the paths on which the reference leads into it.
        for (id, var state) in reached where accesses[id]?.place.local == local {
            change(&state)
            reached[id] = state
        }

        // Change it on the others.
        if var state = passedOver[local] {
            change(&state)
            passedOver[local] = state
        }
    }

    /// What `local` holds once a move takes the value of the place that the reference leads to, or nil where no path
    /// leads to a place in it or passes it over. `state`, where given, is what `local` holds before the move on every
    /// path, in place of what is known of each.
    func afterMove(
        outOf local: consuming LocalID,
        holding state: borrowing LocalState? = nil,
        in accesses: borrowing BodyAccesses,
    ) -> LocalState? {
        // Start from the paths on which the local keeps its value.
        let state = copy state
        var after = passedOver[local].map { state ?? $0 }

        // Add those that lead to each place in it, which lose the place's value.
        for (id, found) in reached {
            guard let access = accesses[id], access.place.local == local else {
                continue
            }
            var left = state ?? found
            left.move(access.place, at: access.range)
            after = after.map { $0.joined(with: left) } ?? left
        }
        return after
    }
}
