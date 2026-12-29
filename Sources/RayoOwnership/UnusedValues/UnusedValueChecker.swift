import RayoCheckedModule
import RayoDiagnostics
import RayoIR
import RayoSource

/// Checks that some code reads each value a program assigns to a local, or to a field inside one, and each value the
/// function's entry stores in a parameter. Once some path has lent a local to a call that may keep its address, code
/// may read the local through a pointer, which the compiler doesn't track, so each value stored in it from there on
/// counts as read.
enum UnusedValueChecker {
    /// Reports each parameter whose value the entry stores and no code reads, where the source declares it, and each
    /// place that assigns a local, or a field inside one, a value that no code reads, in the body whose places
    /// `places` gives the types of and whose effects `effects` holds, where `uses` says what code after each of its
    /// points uses, and `accesses` says which locals some call may keep the address of.
    static func errors(
        in places: borrowing PlaceTypes,
        effects: consuming BodyEffects,
        uses: borrowing DataflowResults<AccessUseState>,
        accesses: borrowing BodyAccesses,
    ) -> [Diagnostic] {
        // Find the stores that no code reads by the names it uses. Most bodies have none, and need no more analyses.
        let body = places.body
        let parameters = unreadParameters(in: places, uses: uses, accesses: accesses)
        let stores = body.blocks.indices.map { index in
            let block = BlockID(index: index)
            return unreadStores(in: block, of: places, effects: effects[block], uses: uses, accesses: accesses)
        }
        guard stores.contains(where: { !$0.isEmpty }) else {
            return parameters
        }

        // Follow what a `deinit` may read, where the body destroys any value.
        let destroyedAfter = !body.destroysValues ? nil
            : DataflowSolver.solve(
                from: DestroyedValueState(endOf: body),
                through: body,
                effects: copy effects,
                knowing: copy places
            )
        // Where no local is addressed, no store is ever read through a pointer, so there is nothing to walk for.
        let addressedAt = accesses.addressedLocals.isEmpty ? nil
            : DataflowSolver.solve(
                from: AddressedLocalState(entering: body),
                through: body,
                effects: copy effects,
                knowing: copy accesses
            )

        // Find the stores that neither a `deinit` nor a pointer may read.
        let storeErrors = stores.indices.flatMap { index in
            let block = BlockID(index: index)
            let unread = withoutReadsByDeinits(stores[index], in: block, of: places, destroyed: destroyedAfter)
            return errors(of: unread, in: block, addressed: addressedAt)
        }

        // Report each assignment once. A `ref let` has a store in each branch that gives it a place, and the same code
        // runs after them all, so it reads every one of them or none.
        return parameters + storeErrors.joinedByUse()
    }

    /// Where the source writes each place that some run through `body`, whose effects are `effects`, stores a value in,
    /// for the places that the source names.
    static func storeRanges(in body: borrowing IRBody, effects: borrowing BodyEffects) -> Set<SourceLocation> {
        var ranges: Set<SourceLocation> = []
        for block in effects.orders.postorder {
            for case .store(let destination) in effects[block].all
                where body.locals[destination.place.root.holder.index].name != nil {
                ranges.insert(destination.range)
            }
        }
        return ranges
    }

    /// The parameters whose values the function's entry stores and no code reads, each reported where the source
    /// declares it, naming the statement that drops it, in the body whose places `places` gives the types of, where
    /// `uses` says what code reads after each of its points, and `accesses` are the body's.
    private static func unreadParameters(
        in places: borrowing PlaceTypes,
        uses: borrowing DataflowResults<AccessUseState>,
        accesses: borrowing BodyAccesses,
    ) -> [Diagnostic] {
        // What code reads from the entry on, which every path through the function starts at, is the state at the
        // first point of the first block.
        let (body, types) = (places.body, places.types)
        var unread: [Diagnostic] = []
        uses.walk(BlockID(index: 0)) { point, state in
            guard point == 0 else {
                return
            }
            unread = body.locals.indices.compactMap { index in
                // Keep only a parameter whose stored value no code reads.
                let place = Place(root: .local(LocalID(index: index)))
                guard case .source(let name, let kind, let type, let range) = body.locals[index],
                      kind.parameterConvention?.isStoredAtEntry == true, !state.values.reads(place, in: accesses) else {
                    return nil
                }

                // Name the statement that drops the value.
                let source = MoveSource(holder: .local(kind), enteredTypes: [], among: types)
                guard let mark = source.dropMark(ofValueCopied: types.copyability(of: type)) else {
                    preconditionFailure("a parameter whose value the entry stores owns it, so '\(name)' can give it up")
                }
                return Diagnostic(.unreadParameter(drop: DropStatement(mark, dropping: name)), at: range)
            }
        }
        return unread
    }

    /// The stores in `block` of a value that no code reads, where `effects` are the block's and `uses` says what code
    /// reads after each of them. A block that no path reaches has no state, and nothing in it is checked.
    private static func unreadStores(
        in block: borrowing BlockID,
        of places: borrowing PlaceTypes,
        effects: borrowing BlockEffects,
        uses: borrowing DataflowResults<AccessUseState>,
        accesses: borrowing BodyAccesses,
    ) -> [UnreadStore] {
        let statementCount = places.body.blocks[block.index].statements.count
        var stores: [UnreadStore] = []
        uses.walk(block) { point, state in
            // The state after a statement is the one at the point after it; the first point follows none.
            guard point > 0, point <= statementCount else {
                return
            }
            let store = unreadStore(
                at: point - 1,
                making: effects[point - 1],
                followedBy: state,
                in: places,
                accesses: accesses
            )
            if let store {
                stores.append(store)
            }
        }
        return stores
    }

    /// The store that the statement at `index` of its block makes, given its `effects`, where it stores a value in a
    /// local that no code reads, where the code after it uses what `uses` holds, or nil where it doesn't.
    private static func unreadStore(
        at index: borrowing Int,
        making effects: borrowing ArraySlice<Effect>,
        followedBy uses: borrowing AccessUseState,
        in places: borrowing PlaceTypes,
        accesses: borrowing BodyAccesses,
    ) -> UnreadStore? {
        // A statement that stores a value does so last, so the code after the statement is the code after the store.
        guard case .store(let destination)? = effects.last else {
            return nil
        }
        // A store that some code reads leaves nothing to report, and nor does one that a pointer may lead to.
        let holders = accesses.holders(of: destination.place)
        guard !uses.values.reads(destination.place, in: accesses), !holders.includePointee else {
            return nil
        }
        // Lowering reads each temporary it writes, and a statement uses its subject whether or not its code reads it.
        // So only a local that the source names leaves a value unread.
        guard let name = places.sourceName(of: destination.place) else {
            return nil
        }
        return UnreadStore(
            statement: index,
            place: destination.place,
            locals: holders.locals,
            error: Diagnostic(.unreadValue(name: name), at: destination.range)
        )
    }

    /// The unread stores of `block`, but for those that a `deinit` which runs later on a value around the place may
    /// read, where `destroyed` says what code after each point destroys; nil where the body destroys nothing.
    private static func withoutReadsByDeinits(
        _ stores: consuming [UnreadStore],
        in block: borrowing BlockID,
        of places: borrowing PlaceTypes,
        destroyed: borrowing DataflowResults<DestroyedValueState>?,
    ) -> [UnreadStore] {
        // Skip blocks with no unread stores.
        guard let destroyed = copy destroyed, !stores.isEmpty else {
            return stores
        }

        // Both walks go backward, so they come to the stores in the same order.
        var pending = stores[...]
        var unread: [UnreadStore] = []
        destroyed.walk(block) { point, state in
            // The state after a statement is the one at the point after it.
            guard let store = pending.first, store.statement + 1 == point else {
                return
            }
            pending.removeFirst()
            if !state.deinitMayRead(store.place, in: places) {
                unread.append(store)
            }
        }
        return unread
    }

    /// Reports unread stores unless an earlier call could still read the local through a pointer, where `addressed`
    /// says which locals such a call was lent before each point; nil where the body has none.
    private static func errors(
        of stores: borrowing [UnreadStore],
        in block: borrowing BlockID,
        addressed: borrowing DataflowResults<AddressedLocalState>?,
    ) -> [Diagnostic] {
        // Skip blocks with no unread stores.
        guard !stores.isEmpty else {
            return []
        }
        guard let addressed = copy addressed else {
            return stores.map(\.error)
        }

        // The backward walk collected stores in reverse order. Match each once on the forward walk.
        var pending = stores[...]
        var errors: [Diagnostic] = []
        addressed.walk(block) { point, state in
            // Take the next store when the walk reaches its statement.
            guard let store = pending.last, store.statement == point else {
                return
            }
            pending.removeLast()

            // A pointer that escaped before this store could read the new value.
            if !store.locals.contains(where: { state.contains($0) }) {
                errors.append(store.error)
            }
        }
        return errors
    }
}

/// A store of a value that no code reads: the index of the statement that makes it in its block, the place it stores
/// in, the locals that may hold that place, and the error that reports it.
private struct UnreadStore {
    let statement: Int
    let place: Place
    let locals: Set<LocalID>
    let error: Diagnostic
}
