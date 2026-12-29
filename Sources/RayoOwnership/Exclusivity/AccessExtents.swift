import RayoCheckedModule
import RayoIR

/// Where one block holds accesses, each of which ends where a point holds it and the next doesn't.
struct HeldAccesses {
    /// Those held where the block begins.
    let atEntry: AccessSet
    /// Those that end just after each statement, highest-numbered first.
    let endingAfter: [[AccessID]]
    /// Those held just before the block's terminator.
    let beforeTerminator: AccessSet
}

/// An access stays live through the last use of any value that depends on it.
/// Where paths join, an access is live if it is live on any incoming path.
struct AccessExtents {
    /// Which accesses are live between the effects of one block, as those live where it begins and what each effect
    /// changes. So the accesses that stay live through the block are held once.
    struct BlockLiveness {
        /// An access that is live on only one side of an effect.
        struct Change {
            /// The position of the effect among those of the block's statements and terminator.
            let effect: Int
            let access: AccessID
        }

        /// Those live before the block's first effect.
        let atEntry: AccessSet
        /// The accesses that each effect starts or stops being live, in the order of the effects.
        let changes: [Change]
    }

    private let body: IRBody
    private let effects: BodyEffects
    /// The body numbers its accesses below this.
    private let accessCount: Int
    /// What code after each point uses, carried backward.
    private let uses: DataflowResults<AccessUseState>
    /// What each local's value depends on at each point, carried forward.
    private let dependencies: DataflowResults<DependencyState>
    /// What the values depend on where the body begins: on no access.
    private let dependenciesAtEntry: DependencyState
    /// The accesses that every path to each point has begun, carried forward.
    private let begun: DataflowResults<BegunAccessState>

    /// Combine later uses with the dependencies and access starts that reach each point.
    init(
        _ body: consuming IRBody,
        effects: consuming BodyEffects,
        uses: consuming DataflowResults<AccessUseState>,
        accessCount: consuming Int,
    ) {
        // Keep the inputs needed to compute liveness within each block.
        self.body = body
        self.effects = effects
        self.accessCount = accessCount
        self.uses = uses

        // Trace which accesses each value depends on and which accesses have begun.
        dependenciesAtEntry = DependencyState(entering: body, accessCount: accessCount)
        let begunEntry = BegunAccessState(accessCount: accessCount)
        dependencies = DataflowSolver.solve(
            from: dependenciesAtEntry,
            through: copy body,
            effects: copy effects,
            knowing: ()
        )
        begun = DataflowSolver.solve(from: begunEntry, through: body, effects: effects, knowing: ())
    }

    /// The blocks that some path reaches, in an order where few accesses start or stop being live between one block and
    /// the next.
    var blocks: [BlockID] { dependencies.blocks }

    /// The accesses live in each block, indexed by `BlockID`. Nil for a block that no path reaches.
    func live() -> [BlockLiveness?] {
        // One tracker goes through all the blocks, so each block costs only what differs from the end of the last one.
        var tracker = LiveAccessTracker(body, entering: dependenciesAtEntry, accessCount: accessCount)
        var live = Array(repeating: nil as BlockLiveness?, count: body.blocks.count)
        for block in blocks {
            live[block.index] = self.live(in: block, tracking: &tracker)
        }
        return live
    }

    /// The accesses live in `block`, which some path reaches, found by moving `tracker` through it.
    private func live(in block: borrowing BlockID, tracking tracker: inout LiveAccessTracker) -> BlockLiveness {
        // Find where the uses of later code change in the block.
        var laterUses = laterUses(in: block)

        // Walk forward through what values depend on, which carries the uses to the accesses behind them.
        var atEntry: AccessSet?
        var changes: [BlockLiveness.Change] = []
        var changed: [AccessID] = []
        dependencies.walkBetweenEffects(of: block) { effectsBefore, state in
            // Come to the block from the point the tracker was left at.
            guard effectsBefore > 0 else {
                let entering = tracker.uses.difference(from: laterUses.atEntry)
                tracker.move(whereUsesDiffer: entering, dependingOn: state, noting: &changed)
                atEntry = tracker.accesses
                return
            }

            // Cross the effect before the point.
            let effect = effectsBefore - 1
            changed.removeAll(keepingCapacity: true)
            tracker.move(whereUsesDiffer: laterUses.takeChange(at: effect), dependingOn: state, noting: &changed)
            for access in changed {
                changes.append(BlockLiveness.Change(effect: effect, access: access))
            }
        }
        guard let atEntry else {
            preconditionFailure("a path that reaches a block reaches it in every analysis")
        }
        return BlockLiveness(atEntry: atEntry, changes: changes)
    }

    /// What later code uses in `block`, which some path reaches: before its first effect, and what changes at each
    /// effect.
    private func laterUses(in block: borrowing BlockID) -> BlockUses {
        // Walk back from the end of the block, where the state notes what each effect changes.
        var changes: [BlockUses.Change] = []
        var atEntry: LaterUses?
        var (seenAccesses, seenReferences) = (0, 0)
        uses.walkBetweenEffects(of: block, preparing: { $0.noteChanges() }) { effectsBefore, state in
            // Take what the effect after the point changed.
            let difference = LaterUses.Difference(
                accesses: state.accesses.ids.changes(after: &seenAccesses),
                readReferences: state.values.readReferences.changes(after: &seenReferences),
            )
            if !difference.isEmpty {
                changes.append(BlockUses.Change(effect: effectsBefore, difference: difference))
            }

            // Keep the uses at the start of the block, where the walk ends.
            if effectsBefore == 0 {
                atEntry = LaterUses(state)
            }
        }

        // The walk comes to the start of any block that some path reaches.
        guard let atEntry else {
            preconditionFailure("a path that reaches a block reaches it in every analysis")
        }
        return BlockUses(atEntry: atEntry, changesFromLast: changes)
    }

    /// Where each block holds the accesses, given those `live` at its points, or nil for a block that no path reaches.
    ///
    /// A point holds each access that is live there or at a later point of some path from it, before anything begins it
    /// again, and that every path to the point has begun. So each path into a block holds every access the block holds
    /// where it begins, and no path ends one that another still holds there. Only a held access can end, since a path
    /// that hasn't begun an access has nothing to end.
    func held(given live: borrowing [BlockLiveness?]) -> [HeldAccesses?] {
        // The last crossing of a block starts from the settled state, so what it leaves here is final.
        var held = Array(repeating: nil as HeldAccesses?, count: body.blocks.count)
        let nothingNeeded = NeededAccesses(accessCount: accessCount)
        DataflowSolver.solve(
            from: nothingNeeded,
            through: body,
            effects: effects,
            knowing: ()
        ) { block, needed, crossed in
            guard let liveness = live[block.index], let begun = begun.boundaryState(of: block) else {
                preconditionFailure("a path that reaches a block reaches it in every analysis")
            }
            held[block.index] = holding(crossed, live: liveness, enteringWith: begun, needing: &needed)
        }
        return held
    }

    /// Takes `needed` back across a block whose effects are `crossed`, and says where the block holds accesses, where
    /// `live` says which are live in it, and `begunAtEntry` holds those that every path into it has begun.
    private func holding(
        _ crossed: borrowing BlockEffects,
        live: borrowing BlockLiveness,
        enteringWith begunAtEntry: borrowing BegunAccessState,
        needing needed: inout NeededAccesses,
    ) -> HeldAccesses {
        // The terminator begins no access, so the point before it holds what its two points need.
        let statementCount = crossed.count - 1
        var point = LivePoint(endOf: live)
        needed.formUnion(point.accesses)
        _ = point.moveBack(before: crossed.effectCount(before: statementCount))
        needed.formUnion(point.accesses)
        var begun = copy begunAtEntry
        begun.apply(crossed.all, in: ())
        let beforeTerminator = needed.ids.intersection(begun.accesses)

        // Walking back, an access ends after the statement that first needs it, or that begins it for nothing.
        var ending = Array(repeating: [] as [AccessID], count: statementCount)
        for index in ending.indices.reversed() {
            let begunHere = crossed[index].compactMap(\.begunAccess)
            for access in begunHere where !needed.ids.contains(access) {
                ending[index].append(access)
            }

            // Before the statement, an access it begins is neither needed nor begun on every path.
            needed.apply(crossed[index], in: ())
            begun.undo(crossed[index])

            // Of the accesses live before the statement, only one that isn't live after it, or that it begins, can be
            // needed no longer than here.
            let changed = point.moveBack(before: crossed.effectCount(before: index))
            for access in changed + begunHere where point.accesses.contains(access) && !needed.ids.contains(access) {
                needed.insert(access)
                if begun.accesses.contains(access) {
                    ending[index].append(access)
                }
            }
            ending[index].sort(by: >)
        }

        // What is left is needed where the block begins, which holds what every path into it has begun.
        return HeldAccesses(
            atEntry: needed.ids.intersection(begunAtEntry.accesses),
            endingAfter: ending,
            beforeTerminator: beforeTerminator
        )
    }
}

/// The accesses live at a point of a block, which moves back from the block's end.
private struct LivePoint {
    private(set) var accesses: AccessSet
    /// What the effects before the point change.
    private var changesBefore: ArraySlice<AccessExtents.BlockLiveness.Change>

    /// The point after the last effect of the block that `live` describes.
    init(endOf live: borrowing AccessExtents.BlockLiveness) {
        accesses = live.atEntry
        changesBefore = live.changes[...]
        for change in live.changes {
            accesses.toggle(change.access)
        }
    }

    /// Moves back to just before the effect at `effect`, and returns the accesses that some effect on the way starts
    /// or stops being live.
    mutating func moveBack(before effect: borrowing Int) -> [AccessID] {
        var changed: [AccessID] = []
        while let change = changesBefore.last, change.effect >= effect {
            changesBefore.removeLast()
            accesses.toggle(change.access)
            changed.append(change.access)
        }
        return changed
    }
}

/// What later code uses at the points of one block.
private struct BlockUses {
    /// An effect that later code uses other things before than after.
    struct Change {
        /// The position of the effect among those of the block's statements and terminator.
        let effect: Int
        let difference: LaterUses.Difference
    }

    /// The uses before the block's first effect.
    let atEntry: LaterUses
    /// The changes not taken yet, from the last effect to the first.
    private var changes: [Change]

    init(atEntry: consuming LaterUses, changesFromLast changes: consuming [Change]) {
        self.atEntry = atEntry
        self.changes = changes
    }

    /// Takes what changes at the effect at `effect`, where each earlier change is taken already.
    mutating func takeChange(at effect: borrowing Int) -> LaterUses.Difference {
        guard let next = changes.last, next.effect == effect else {
            return LaterUses.Difference()
        }
        changes.removeLast()
        return next.difference
    }
}

private extension Effect {
    /// The access that the effect begins, or nil where it begins none.
    var begunAccess: AccessID? {
        if case .begin(let id, _) = self {
            id
        } else {
            nil
        }
    }
}
