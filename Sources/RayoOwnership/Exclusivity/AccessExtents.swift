import RayoCheckedModule
import RayoIR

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
    /// What code after each point uses, carried backward.
    private let uses: DataflowResults<AccessUseState>
    /// What each local's value depends on at each point, carried forward.
    private let dependencies: DataflowResults<DependencyState>
    /// The accesses that some path to each point has not begun, carried forward.
    private let unbegun: DataflowResults<UnbegunAccessState>
    /// Whether some statement makes a value in each local depend on an access, indexed by `LocalID`. A read of any
    /// other local keeps no access live.
    private let holdsDependentValue: [Bool]

    /// Combine later uses with the dependencies and access starts that reach each point.
    init(
        _ body: consuming IRBody,
        effects: consuming BodyEffects,
        uses: consuming DataflowResults<AccessUseState>,
        accessCount: borrowing Int
    ) {
        // Keep the inputs needed to compute liveness within each block.
        self.body = body
        self.effects = effects
        self.uses = uses
        holdsDependentValue = Self.localsHoldingDependentValues(in: body)

        // Trace which accesses each value depends on and which accesses have yet to begin.
        let dependencyEntry = DependencyState(entering: body, accessCount: accessCount)
        let unbegunEntry = UnbegunAccessState(accessCount: accessCount)
        dependencies = DataflowSolver.solve(
            from: dependencyEntry,
            through: copy body,
            effects: copy effects,
            knowing: ()
        )
        unbegun = DataflowSolver.solve(from: unbegunEntry, through: body, effects: effects, knowing: ())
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

    /// The accesses held at each point of each block, given those `live` there, or nil for a block that no path
    /// reaches: each that is live at the point or at a later point of some path from it, before anything begins it
    /// again, and that every path to the point has begun. So each path into a block holds every access the block holds
    /// where it begins, and no path ends one that another still holds there. Only a held access can end, since a path
    /// that hasn't begun an access has nothing to end.
    func held(given live: consuming [[Set<AccessID>]?]) -> [[Set<AccessID>]?] {
        let needed = carriedBack(live)
        return needed.indices.map { index in
            guard let points = needed[index] else {
                return nil
            }
            var held = points
            unbegun.walk(BlockID(index: index)) { point, state in
                held[point] = points[point].filter { !state.contains($0) }
            }
            return held
        }
    }

    /// `live` carried back along every path: each access live at a point is also in the set at each point before it,
    /// back to the statement that begins it. Where paths join, each path into the join takes what is live where the
    /// join begins.
    private func carriedBack(_ live: consuming [[Set<AccessID>]?]) -> [[Set<AccessID>]?] {
        var carried = live
        var changed = true
        while changed {
            changed = false
            for index in body.blocks.indices.reversed() {
                guard let points = carried[index] else {
                    continue
                }
                let block = body.blocks[index]

                // After the terminator, the block needs what each block it goes to needs where that block begins.
                var next = points
                for successor in block.terminator.successors {
                    next[next.count - 1].formUnion(carried[successor.index]?.first ?? [])
                }

                // Before the terminator and each statement, it needs what the point after needs, but for an access
                // the statement begins.
                next[block.statements.count].formUnion(next[block.statements.count + 1])
                for statement in block.statements.indices.reversed() {
                    var after = next[statement + 1]
                    block.statements[statement].forEachEffect { effect in
                        if case .begin(let id, _) = effect {
                            after.remove(id)
                        }
                    }
                    next[statement].formUnion(after)
                }

                if next != points {
                    carried[index] = next
                    changed = true
                }
            }
        }
        return carried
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
