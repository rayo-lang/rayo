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
    /// Statement boundaries guide end insertion. Individual effects determine conflicts.
    struct BlockLiveness {
        /// Point `i` precedes statement `i`. The final two points surround the block's terminator.
        let atPoints: [Set<AccessID>]
        let afterEffects: [Set<AccessID>]
    }

    private let body: IRBody
    private let effects: BodyEffects
    /// The body numbers its accesses below this.
    private let accessCount: Int
    /// What code after each point uses, carried backward.
    private let uses: DataflowResults<AccessUseState>
    /// What each local's value depends on at each point, carried forward.
    private let dependencies: DataflowResults<DependencyState>
    /// The accesses that every path to each point has begun, carried forward.
    private let begun: DataflowResults<BegunAccessState>
    /// Whether some statement makes a value in each local depend on an access, indexed by `LocalID`. A read of any
    /// other local keeps no access live.
    private let holdsDependentValue: [Bool]

    /// Combine later uses with the dependencies and access starts that reach each point.
    init(
        _ body: consuming IRBody,
        effects: consuming BodyEffects,
        uses: consuming DataflowResults<AccessUseState>,
        accessCount: consuming Int
    ) {
        // Keep the inputs needed to compute liveness within each block.
        self.body = body
        self.effects = effects
        self.uses = uses
        self.accessCount = accessCount
        holdsDependentValue = Self.localsHoldingDependentValues(in: body)

        // Trace which accesses each value depends on and which accesses have begun.
        let dependencyEntry = DependencyState(entering: body, accessCount: accessCount)
        let begunEntry = BegunAccessState(accessCount: accessCount)
        dependencies = DataflowSolver.solve(
            from: dependencyEntry,
            through: copy body,
            effects: copy effects,
            knowing: ()
        )
        begun = DataflowSolver.solve(from: begunEntry, through: body, effects: effects, knowing: ())
    }

    /// Whether some statement of `body` makes a value in each of its locals depend on an access, indexed by `LocalID`.
    private static func localsHoldingDependentValues(in body: borrowing IRBody) -> [Bool] {
        var holds = Array(repeating: false, count: body.locals.count)
        for block in body.blocks {
            for case .depend(let place, _) in block.statements {
                if let local = place.local {
                    holds[local.index] = true
                }
            }
        }
        return holds
    }

    /// The accesses live at each point of `block`, and just after each of its effects. Nil where no path reaches the
    /// block.
    func live(in block: borrowing BlockID) -> BlockLiveness? {
        let crossings = effects[block]
        let states = crossings.all.count + 1

        // Walk back through what later code uses, keeping the accesses it uses and the locals it reads that may hold
        // a dependent value, before the block's first effect and after each of its effects.
        var used = Array(repeating: LaterUses(accesses: [], readDependentLocals: []), count: states)
        let reached = uses.walkBetweenEffects(of: block) { effectsBefore, state in
            let readDependentLocals = state.values.readLocals.filter { holdsDependentValue[$0.index] }
            used[effectsBefore] = LaterUses(accesses: state.accesses.ids, readDependentLocals: readDependentLocals)
        }
        guard reached else {
            return nil
        }

        // Walk forward through what values depend on, which carries the uses to the accesses behind them.
        var live = Array(repeating: Set<AccessID>(), count: states)
        dependencies.walkBetweenEffects(of: block) { effectsBefore, state in
            live[effectsBefore] = Self.live(using: used[effectsBefore], dependingOn: state)
        }

        // A point comes after every effect of the statements before it, and the last point after the terminator's.
        var atPoints = [live[0]]
        var effectsBefore = 0
        for crossing in crossings {
            effectsBefore += crossing.count
            atPoints.append(live[effectsBefore])
        }
        return BlockLiveness(atPoints: atPoints, afterEffects: Array(live.dropFirst()))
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
            held[block.index] = holding(crossed, liveAt: liveness.atPoints, enteringWith: begun, needing: &needed)
        }
        return held
    }

    /// Takes `needed` back across a block whose effects are `crossed`, and says where the block holds accesses, where
    /// `live` holds those live at each of its points, and `begunAtEntry` those that every path into it has begun.
    private func holding(
        _ crossed: borrowing BlockEffects,
        liveAt live: borrowing [Set<AccessID>],
        enteringWith begunAtEntry: borrowing BegunAccessState,
        needing needed: inout NeededAccesses,
    ) -> HeldAccesses {
        // The terminator begins no access, so the point before it holds what its two points need.
        let statementCount = crossed.count - 1
        for access in live[statementCount + 1].union(live[statementCount]) {
            needed.insert(access)
        }
        var begun = copy begunAtEntry
        begun.apply(crossed.all, in: ())
        let beforeTerminator = needed.ids.intersection(begun.accesses)

        // Walking back, an access ends after the statement that first needs it, or that begins it for nothing.
        var ending = Array(repeating: [] as [AccessID], count: statementCount)
        for index in ending.indices.reversed() {
            for case .begin(let access, _) in crossed[index] where !needed.ids.contains(access) {
                ending[index].append(access)
            }

            // Before the statement, an access it begins is neither needed nor begun on every path.
            needed.apply(crossed[index], in: ())
            begun.undo(crossed[index])
            for access in live[index] where !needed.ids.contains(access) {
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

    /// The accesses live at a point where later code does what `uses` holds, and values depend on what `dependencies`
    /// holds: those the code uses, those they depend on, and those that the values it reads depend on.
    private static func live(
        using uses: borrowing LaterUses,
        dependingOn dependencies: borrowing DependencyState
    ) -> Set<AccessID> {
        var live = uses.accesses
        for access in uses.accesses {
            live.formUnion(dependencies.dependencies(of: access))
        }
        for local in uses.readDependentLocals {
            live.formUnion(dependencies.dependencies(of: local))
        }
        return live
    }
}

/// What the code after a point uses: the accesses it uses, and the locals it reads a value inside, of those that may
/// hold a value that depends on an access.
private struct LaterUses {
    var accesses: Set<AccessID>
    var readDependentLocals: [LocalID]
}
