import RayoCheckedModule
import RayoIR
import RayoSource

/// What each local of a function, and each place moved out of one, holds at a point.
struct InitializationState: DataflowState {
    /// Called with a place that a statement or terminator uses, or a part of a local it stores to, where the source
    /// names it, and why the place, or the value around the part, may hold no value just before it does.
    typealias UseVisitor = (Place, SourceLocation, MissingValue) -> Void
    /// Called with a whole local, or the whole place a reference names, that a statement stores to, and what it holds
    /// just before it does.
    typealias StoreVisitor = (Destination, PlaceState) -> Void

    /// Indexed by `LocalID`. Blocks change few locals, so their states share the rest.
    private var locals: PersistentArray<LocalState>

    /// What the locals that each reference which lowering added may lead to hold, path by path, for each that a path
    /// has given a place. Few have one at once, so a change to a local looks at few, however many the function has.
    private var foundLocals = PersistentMap<LocalID, FoundLocals>()

    /// The state on entry to `body`, where its function's parameters hold their arguments, and its other locals hold
    /// nothing yet.
    init(entering body: borrowing IRBody) {
        locals = PersistentArray(body.locals.map { $0.parameterConvention != nil ? .initialized : .declared })
    }

    /// What `local` holds, and each place moved out of it.
    subscript(local: LocalID) -> LocalState {
        locals[local.index]
    }

    func merged(with other: borrowing InitializationState) -> InitializationState {
        var merged = self
        merged.locals = locals.merged(with: other.locals) { $0.joined(with: $1) }
        // A reference that only one side has given a place leads where that side says.
        merged.foundLocals = foundLocals.merged(with: other.foundLocals) { $0.merged(with: $1) }
        return merged
    }

    var direction: DataflowDirection { .forward }

    mutating func apply(_ effect: consuming Effect, in accesses: borrowing BodyAccesses) {
        apply(effect, in: accesses, use: { _, _, _ in }, store: { _, _ in })
    }

    /// Applies what `effect` does to the locals, in the body that `accesses` come from. On the way, it hands `use` the
    /// place that a read, a move or an access uses where it may hold no value, and the destination of a store where
    /// that lies inside a local that may not hold the rest of its value, and hands `store` the destination of a store
    /// where that is a whole local.
    mutating func apply(
        _ effect: consuming Effect,
        in accesses: borrowing BodyAccesses,
        use: borrowing UseVisitor,
        store: borrowing StoreVisitor,
    ) {
        switch effect {
        // A read uses the place and leaves its value in it.
        case .read(let place, let range):
            visitUse(of: place, at: range, in: accesses, use: use)

        // A move uses the place and takes its value.
        case .move(let place, let range):
            visitUse(of: place, at: range, in: accesses, use: use)
            switch place.root {
            case .local(let local):
                change(local, in: accesses) { $0.move(place, at: range) }
            case .referent(let reference):
                moveValue(through: reference, in: accesses)
            case .pointee:
                break
            }

        // A loop's next element leaves an array whose value is the elements from the counter on, and the counter passes
        // the element. So the array still holds a whole value, which the next pass takes from or the loop's end drops.
        case .moveNext(let place, let range):
            visitUse(of: place, at: range, in: accesses, use: use)

        case .store(let destination):
            assign(destination, in: accesses, use: use, store: store)

        // An access uses its place, whose value it reads or changes, and leaves the value there. One that only finds
        // the place leaves its use to the access that reaches it later.
        case .begin(_, let access):
            if access.kind != .locate {
                visitUse(of: access.place, at: access.range, in: accesses, use: use)
            }

        // A reference now leads to the place that the access found. Any other dependence leaves its place's value as it
        // is.
        case .depend(let reference, let id):
            if let reference = reference.local, let access = accesses[id], access.kind == .locate {
                follow(reference, to: access.place, foundBy: id, in: accesses)
            }

        // A declaration, or a retirement, leaves the local without a value, even one an earlier pass of a loop gave it,
        // and a reference without a place.
        case .declare(let local),
            .retire(let local):
            locals[local.index] = .declared
            foundLocals[local] = nil

        // A destruction takes the place's value, if it holds one, and so uses none that may be missing.
        case .destroy(let place):
            if let local = place.local {
                change(local, in: accesses) { $0.destroy(place) }
            }

        // The temporary takes what the place holds, whatever that is. The store that follows sees the place as it was,
        // so that a second value for a `let` is still an error. A place that no local holds always has a value.
        case .displace(let place, let temporary):
            locals[temporary.index] = place.local.map { local in
                locals[local.index].valueTaken(from: place)
            } ?? .initialized

        // Reaching a place through an access and ending one use only the value that the access's beginning used, and
        // leaving the function uses none. Nor does keeping a subject in use, since nothing reads it there.
        case .use,
            .end,
            .exit,
            .keepInUse:
            break
        }
    }

    /// Hands `store` the state of `destination` where it is a whole local or the whole place a reference names, or
    /// `use` what the part's store may miss around it, then gives the place a value. The compiler doesn't track what a
    /// pointer's address holds, so a store there hands on nothing.
    private mutating func assign(
        _ destination: borrowing Destination,
        in accesses: borrowing BodyAccesses,
        use: borrowing UseVisitor,
        store: borrowing StoreVisitor
    ) {
        let place = destination.place
        guard let id = place.local else {
            // A reference always names a place that holds a value.
            if case .referent = place.root, place.steps.isEmpty {
                store(destination, .initialized)
            }
            return
        }
        let local = locals[id.index]
        if place.steps.isEmpty {
            // A store to a whole local gives it a value, whatever it held. One that needs an earlier value was reported
            // where a path has none, and gives none there, so the store that should have come before is no second one.
            store(destination, local.whole)
            if destination.requirement == .assigned, local.whole.isUnassignedOnSomePath {
                return
            }
        } else if let missing = local.missingValue(forStoreTo: place) {
            // A store to a part changes part of a value that the local must already hold around it.
            use(place, destination.range, missing)
        }
        change(id, in: accesses) { $0.assign(place) }
    }

    /// Makes `change` to what `local` holds, on every path, those on which a branch found a place in it included.
    private mutating func change(
        _ local: consuming LocalID,
        in accesses: borrowing BodyAccesses,
        _ change: borrowing (inout LocalState) -> Void,
    ) {
        // Change it where the paths meet.
        change(&locals[local.index])

        // Change it for each reference that may lead to it.
        changeFound(local, in: accesses, change)
    }

    /// Makes `change` to what `local` holds on the paths of each reference that a branch gave a place.
    private mutating func changeFound(
        _ local: borrowing LocalID,
        in accesses: borrowing BodyAccesses,
        _ change: borrowing (inout LocalState) -> Void,
    ) {
        for (reference, var found) in foundLocals.entries(among: accesses.references(leadingTo: local)) {
            found.change(copy local, in: accesses, change)
            foundLocals[reference] = found
        }
    }

    /// Moves the value out of the place that `reference` leads to, which is another place for each branch that gave it
    /// one. Each place loses its value on the paths that found it, and keeps it on the others.
    private mutating func moveValue(through reference: consuming LocalID, in accesses: borrowing BodyAccesses) {
        // Only a reference that lowering added gives up a value.
        guard let found = foundLocals[reference] else {
            return
        }
        foundLocals[reference] = nil

        // Each local that a branch may give up a value of keeps what the paths leave in it.
        for local in accesses.localsTaken(through: reference) {
            // What another reference knows of the local doesn't tell this one's branches apart, so the local may have
            // kept its value there wherever some branch passes it over.
            changeFound(local, in: accesses) { state in
                state = found.afterMove(outOf: local, holding: state, in: accesses) ?? state
            }

            // Where the paths meet, the local holds what each of them left in it.
            if let state = found.afterMove(outOf: local, in: accesses) {
                locals[local.index] = state
            }
        }
    }

    /// Has `reference` lead to `place`, which the access `id` found, on the paths that come here.
    private mutating func follow(
        _ reference: consuming LocalID,
        to place: borrowing Place,
        foundBy id: consuming AccessID,
        in accesses: borrowing BodyAccesses,
    ) {
        switch place.root {
        // The place needs what its local holds from here on.
        case .local(let local):
            let others = accesses.localsTaken(through: reference).subtracting([local])
            foundLocals[reference] = FoundLocals(
                reached: [id: locals[local.index]],
                passedOver: Dictionary(uniqueKeysWithValues: others.map { ($0, locals[$0.index]) }),
            )
        // A place found through another such reference needs what that one does. Any other reference names a place that
        // holds a value.
        case .referent(let other):
            foundLocals[reference] = foundLocals[other]
        case .pointee:
            foundLocals[reference] = nil
        }
    }

    /// Hands `use` the place that an effect uses, which the source names at `range`, where it may hold no value, or
    /// each such place that a branch found for it. The compiler doesn't track what a pointer's address holds, and a
    /// reference of the source always names a place that holds a value, so a use of either hands on nothing.
    private func visitUse(
        of place: borrowing Place,
        at range: borrowing SourceLocation,
        in accesses: borrowing BodyAccesses,
        use: borrowing UseVisitor,
    ) {
        // Look at all that the use needs in place.
        let place = place.neededWhole
        switch place.root {
        // A place that holds its whole value on every path leaves nothing to hand on.
        case .local(let local):
            if let missing = locals[local.index].missingValue(forUseOf: place) {
                use(place, range, missing)
            }

        // Each branch's place needs its value on the paths that found it.
        case .referent(let reference):
            guard let found = foundLocals[reference] else {
                return
            }
            accesses.forEachReached(by: copy place, at: copy range) { reached in
                if let id = reached.foundBy, let missing = found.reached[id]?.missingValue(forUseOf: reached.place) {
                    use(reached.place, reached.range, missing)
                }
            }

        case .pointee:
            break
        }
    }
}

private extension Place {
    /// The place that must hold its whole value where code uses this one: the enum around a tag, since a type's layout
    /// may keep the tag in bits that the payload leaves spare, and otherwise the place itself.
    var neededWhole: Place {
        steps.last == .discriminant ? prefix(steps.count - 1) : self
    }
}
