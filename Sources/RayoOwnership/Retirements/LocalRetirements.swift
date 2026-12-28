import RayoCheckedModule
import RayoIR

/// Writes the retirement of each local that a declaration starts the life of into a function's body, after the last
/// point on each path where later code uses it before a declaration starts its life again. A local that no
/// declaration starts, such as a parameter, lives as long as the call, and never retires, and so does one lent to a
/// call that may keep its address, since a pointer may reach it after its last use. A `deinit` that keeps the address
/// of the value it destroys keeps no local alive, since no code may read a destroyed value. It holds one body, and
/// which locals later code uses at each point of it.
struct LocalRetirements {
    private let body: IRBody
    /// The locals that some statement of the body declares, and that no access lends to a call that may keep its
    /// address.
    private let declared: Set<LocalID>
    private let localUses: BodyAccesses
    /// The effects of each statement and terminator of the body.
    private let effects: BodyEffects
    /// Which locals later code uses at each point of the body.
    private let useStates: DataflowResults<LocalUseState>

    /// Retire declared locals after their last use unless a pointer may still reach them.
    static func written(into body: consuming IRBody, accesses: consuming BodyAccesses) -> IRBody {
        // A body that declares no local, or only addressed ones, has none to retire.
        let declared = declaredLocals(in: body).subtracting(accesses.addressedLocals)
        guard !declared.isEmpty else {
            return body
        }

        return LocalRetirements(body: body, declared: declared, accesses: accesses).written()
    }

    private init(body: consuming IRBody, declared: consuming Set<LocalID>, accesses: consuming BodyAccesses) {
        self.body = body
        self.declared = declared
        localUses = accesses
        effects = BodyEffects(body)
        useStates = DataflowSolver.solve(
            from: LocalUseState(leaving: body),
            through: body,
            effects: effects,
            knowing: localUses,
        )
    }

    /// The locals that some statement of `body` declares.
    private static func declaredLocals(in body: borrowing IRBody) -> Set<LocalID> {
        var declared: Set<LocalID> = []
        for block in body.blocks {
            for statement in block.statements {
                statement.forEachEffect { effect in
                    if case .declare(let local) = effect {
                        declared.insert(local)
                    }
                }
            }
        }
        return declared
    }

    /// The body with the retirements written in after its statements and on its edges.
    private func written() -> IRBody {
        let walked = body.blocks.indices.map { retiringInside(BlockID(index: $0)) }
        var retired = body
        var edges: [EdgeStatements] = []
        for (index, walk) in walked.enumerated() {
            // A block that no path reaches uses no local.
            guard let walk else {
                continue
            }
            let block = BlockID(index: index)
            retired.blocks[index] = walk.block

            edges += EdgeStatements.leaving(block, of: body) { target in
                guard let entry = walked[target.index]?.entry else {
                    preconditionFailure("a path that reaches a block reaches each block it goes on to")
                }
                return retirements(onEdgeFrom: walk, into: entry)
            }
        }
        return EdgeStatements.written(edges, into: retired)
    }

    /// `block` with the retirement of each local that stops being in use at one of its statements written in after
    /// it, or nil for a block that no path reaches. A terminator that leaves the function retires nothing, since the
    /// function's return ends every life.
    private func retiringInside(_ block: borrowing BlockID) -> RetiringBlock? {
        let original = body.blocks[block.index]
        let statements = original.statements
        // Only the statements that retire some local are kept, so a block that retires none allocates nothing here.
        var retirementsAfter: [(statement: Int, retirements: [Statement])] = []
        var entry: LocalUseState?
        var exit: LocalUseState?
        useStates.walk(block) { point, state in
            if point == 0 {
                entry = state
            }
            if point == statements.count + 1 {
                exit = state
            }
            // Each point from the second through the one just before the terminator lies just after a statement.
            guard point > 0, point <= statements.count else {
                return
            }
            let retirements = retirements(after: statements[point - 1], unusedIn: state)
            if !retirements.isEmpty {
                retirementsAfter.append((point - 1, retirements))
            }
        }
        guard let entry, let exit else {
            return nil
        }
        // The terminator's effects follow those of the block's statements.
        let terminatorEffects = effects[block][statements.count]

        // A block whose statements retire no local keeps them as they are.
        guard !retirementsAfter.isEmpty else {
            return RetiringBlock(block: original, terminatorEffects: terminatorEffects, entry: entry, exit: exit)
        }

        // Each statement's retirements follow it, in the order of the statements.
        var pending = retirementsAfter.sorted { $0.statement < $1.statement }[...]
        var retired: [Statement] = []
        retired.reserveCapacity(statements.count + retirementsAfter.reduce(0) { $0 + $1.retirements.count })
        for (index, statement) in statements.enumerated() {
            retired.append(statement)
            if pending.first?.statement == index {
                retired += pending.removeFirst().retirements
            }
        }
        let written = BasicBlock(statements: retired, terminator: original.terminator)
        return RetiringBlock(block: written, terminatorEffects: terminatorEffects, entry: entry, exit: exit)
    }

    /// The statements that retire each declared local that `statement` declares or uses, and that no code after it
    /// uses, as `after` says.
    private func retirements(
        after statement: borrowing Statement,
        unusedIn after: borrowing LocalUseState
    ) -> [Statement] {
        // Only a declaration or a retirement takes a local out of use, so a local in use before a statement and not
        // after it is one the statement uses. A declaration's life ends at once where no code after it uses the local.
        var retiring: Set<LocalID> = []
        statement.forEachEffect { effect in
            if case .declare(let local) = effect {
                retire(local, unusedIn: after, among: &retiring)
            } else {
                localUses.forEachLocal(usedBy: effect) { retire($0, unusedIn: after, among: &retiring) }
            }
        }
        return retirements(of: retiring)
    }

    /// Adds `local` to `retiring` where a declaration starts its life and no later code uses it, as `after` says.
    private func retire(
        _ local: consuming LocalID,
        unusedIn after: borrowing LocalUseState,
        among retiring: inout Set<LocalID>,
    ) {
        guard declared.contains(local), !after.uses(local) else {
            return
        }
        retiring.insert(local)
    }

    /// The statements that retire, on an edge from the block `walk` walked into a block that begins where `entry`
    /// holds, each declared local in use before the walked block's terminator and not where the edge goes.
    private func retirements(
        onEdgeFrom walk: borrowing RetiringBlock,
        into entry: borrowing LocalUseState
    ) -> [Statement] {
        // After the terminator, later code uses what the blocks it goes on to use where they begin, so that state
        // shares most of its parts with the target's, and comparing the two costs only the parts that differ.
        var retiring = Set(walk.exit.localsUsed(notUsedIn: entry).filter(declared.contains))

        // The terminator may use a local itself, such as a branch's condition, that the target doesn't.
        for effect in walk.terminatorEffects {
            localUses.forEachLocal(usedBy: effect) { retire($0, unusedIn: entry, among: &retiring) }
        }
        return retirements(of: retiring)
    }

    /// The statements that retire `locals`, in the order of their IDs.
    private func retirements(of locals: borrowing Set<LocalID>) -> [Statement] {
        locals.sorted().map(Statement.retire)
    }
}

/// A block with the retirements that its statements make written in, and what later code uses at its two ends, which
/// the edges into and out of it retire by.
private struct RetiringBlock {
    let block: BasicBlock
    /// The effects of the block's terminator.
    let terminatorEffects: ArraySlice<Effect>
    /// What later code uses where the block begins.
    let entry: LocalUseState
    /// What later code uses just after the block's terminator.
    let exit: LocalUseState
}
