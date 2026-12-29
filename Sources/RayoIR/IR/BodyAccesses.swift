import RayoCheckedModule
import RayoSource

/// Where a place may lie, once each reference on the way to it is followed to the places it may name.
public struct PlaceHolders: Equatable, Sendable {
    /// The locals whose own storage may hold the place.
    public internal(set) var locals: Set<LocalID> = []
    /// Whether the place may lie at a pointer's address, which can lead anywhere.
    public internal(set) var includePointee = false

    /// Adds each of the places where `other` says a place may lie.
    mutating func formUnion(_ other: borrowing PlaceHolders) {
        locals.formUnion(other.locals)
        includePointee = includePointee || other.includePointee
    }
}

/// A place that code reaches, and where the source names it.
public struct ReachedPlace: Sendable {
    public let place: Place
    public let range: SourceLocation
    /// The access that found the place in a branch, where a reference that lowering added leads code there.
    public let foundBy: AccessID?
}

/// A snapshot of the accesses begun in one body. Inserting ends or splitting edges preserves it.
public struct BodyAccesses {
    private var accesses: [AccessID: Access] = [:]
    /// Slots needed to index by access ID, including gaps.
    public private(set) var capacity = 0
    /// Locals whose addresses may remain in use after a call returns.
    public private(set) var addressedLocals: Set<LocalID> = []

    /// Where the place that each reference names may lie, for each that some path gives a place.
    private var referentHolders: [LocalID: PlaceHolders] = [:]

    /// The accesses that find each reference which lowering adds its place, one for each path that gives it one.
    private var locatingAccesses: [LocalID: [Access]] = [:]

    /// The places that each reference which lowering adds may lead to, one for each path that gives it one, and none of
    /// them through another such reference.
    private var locatedPlaces: [LocalID: [ReachedPlace]] = [:]

    /// The locals of the source, and the temporaries followed too, that the branches give up a value of, by the taken
    /// reference that leads to it.
    private var takenLocals: [LocalID: Set<LocalID>] = [:]

    /// The references which lowering adds that may lead to each local, or to the place that it names, in the order of
    /// their IDs.
    private var leadingReferences: [LocalID: [LocalID]] = [:]

    /// Indexes every access begun in the body and records which locals have their addresses taken. A move through a
    /// taken reference is followed to the locals of the source, and to each temporary that `followsTemporary` names.
    public init(
        _ body: borrowing IRBody,
        followingMovesTo followsTemporary: (LocalID) -> Bool = { _ in false },
    ) {
        // Index the accesses, and set aside the places whose addresses a call may keep.
        var addressedPlaces: [Place] = []
        for block in body.blocks {
            for case .begin(let id, let access) in block.statements {
                accesses[id] = access
                capacity = max(capacity, id.index + 1)
                if access.isAddressed {
                    addressedPlaces.append(access.place)
                }
            }
        }

        // Find the locals that hold those places once every reference has been followed.
        followReferences(in: body, to: followsTemporary)
        for place in addressedPlaces {
            addressedLocals.formUnion(holders(of: place).locals)
        }
    }

    /// Where `place` may lie. A reference may name a different place on each path that gives it one.
    public func holders(of place: borrowing Place) -> PlaceHolders {
        switch place.root {
        case .local(let local):
            PlaceHolders(locals: [local])
        case .pointee:
            PlaceHolders(includePointee: true)
        // A reference that no path gives a place names none, and only code that never runs uses it.
        case .referent(let reference):
            referentHolders[reference] ?? PlaceHolders()
        }
    }

    /// Lends `visit` each place that code may reach where it reaches `place`, which the source names at `range`:
    /// `place` itself, or, where a reference that lowering added leads to it, the part that lies in the place of each
    /// branch that gives the reference one. The analyses ask this of every place, and few lead through a reference.
    public func forEachReached(
        by place: consuming Place,
        at range: consuming SourceLocation,
        _ visit: borrowing (ReachedPlace) -> Void,
    ) {
        // Most places are reached as they are.
        guard case .referent(let reference) = place.root, let located = locatedPlaces[reference] else {
            visit(ReachedPlace(place: place, range: range, foundBy: nil))
            return
        }

        // Go the rest of the way from where each branch leads.
        let steps = place.steps
        for found in located {
            let part = Place(root: found.place.root, steps: found.place.steps + steps)
            visit(ReachedPlace(place: part, range: found.range, foundBy: found.foundBy))
        }
    }

    /// The accesses that find `reference` its place, one for each path that gives it one. The place of each may lie in
    /// what another reference names, which `forEachReached` would follow on; none for a reference of the source.
    public func accesses(locating reference: borrowing LocalID) -> [Access] {
        locatingAccesses[reference] ?? []
    }

    /// The locals of the source, and the temporaries followed too, that a move through `reference`, a taken one, may
    /// take a value out of; none for any other reference. Any other temporary that holds a branch's value is left out,
    /// since no code uses it after the move.
    public func localsTaken(through reference: borrowing LocalID) -> Set<LocalID> {
        takenLocals[reference] ?? []
    }

    /// The references which lowering adds that may lead to a place in `local`, or in what `local` names, in the order
    /// of their IDs. What code does with such a place concerns only these, and most locals have none.
    public func references(leadingTo local: borrowing LocalID) -> [LocalID] {
        leadingReferences[local] ?? []
    }

    /// Whether `place` and `other` may share memory when the code runs, given what each reference may name.
    public func mayOverlap(_ place: borrowing Place, _ other: borrowing Place) -> Bool {
        // The steps alone tell two places from one root apart.
        guard place.mayOverlap(other) else {
            return false
        }
        guard place.root != other.root else {
            return true
        }

        // Places from two roots lie apart unless one local may hold both, or a pointer may lead to either.
        let (holders, otherHolders) = (holders(of: place), holders(of: other))
        return holders.includePointee || otherHolders.includePointee
            || !holders.locals.isDisjoint(with: otherHolders.locals)
    }

    /// Finds where the place that each reference of `body` names may lie, through the accesses it depends on.
    private mutating func followReferences(
        in body: borrowing IRBody,
        to followsTemporary: (LocalID) -> Bool,
    ) {
        // Gather the accesses that find each reference its places, which are one for each path that gives it one, and
        // the last of them.
        var referents: [LocalID: [(id: AccessID, access: Access)]] = [:]
        var lastAccesses: [LocalID: AccessID] = [:]
        for block in body.blocks {
            for case .depend(let holder, let id) in block.statements {
                if let reference = holder.local, let access = accesses[id] {
                    referents[reference, default: []].append((id, access))
                    lastAccesses[reference] = max(lastAccesses[reference] ?? id, id)
                }
            }
        }

        // Lowering gives a reference all its places before it begins an access through it, and numbers the accesses as
        // it begins them. So in the order of their last accesses, each finds what those it leads through found.
        for (reference, _) in lastAccesses.sorted(by: { $0.value < $1.value }) {
            var holders = PlaceHolders()
            for (id, access) in referents[reference, default: []] {
                // Find the locals that may hold the place.
                let place = access.place
                if case .referent(let other) = place.root, referents[other] != nil, referentHolders[other] == nil {
                    preconditionFailure("a reference names a place through one that has none yet")
                }
                holders.formUnion(self.holders(of: place))

                // Keep the place itself where the reference only leads to it.
                if access.kind == .locate {
                    locatingAccesses[reference, default: []].append(access)

                    // Follow it to where the place lies.
                    var located = locatedPlaces[reference, default: []]
                    forEachReached(by: place, at: access.range) { reached in
                        let found = reached.foundBy ?? id
                        located.append(ReachedPlace(place: reached.place, range: reached.range, foundBy: found))
                    }
                    locatedPlaces[reference] = located
                }
            }
            referentHolders[reference] = holders

            // Set aside the locals that it may lead to, or through.
            if let located = locatedPlaces[reference] {
                for local in holders.locals.union(located.map(\.place.root.holder)) {
                    leadingReferences[local, default: []].append(reference)
                }
            }

            // Set aside the locals that a move through it may take from and that later code may use.
            if case .temporaryReference(_, isTaken: true) = body.locals[reference.index] {
                takenLocals[reference] = holders.locals.filter {
                    body.locals[$0.index].name != nil || followsTemporary($0)
                }
            }
        }

        // Put the references that lead to each local in the order of their IDs.
        for local in leadingReferences.keys {
            leadingReferences[local]!.sort()
        }
    }

    /// The access begun with this ID, or `nil` if the body never begins it.
    public subscript(id: AccessID) -> Access? {
        accesses[id]
    }

    /// Lends `visit` each local that must be alive for this effect. One may be visited more than once. Each use or end
    /// must have a matching begin in the indexed body.
    public func forEachLocal(usedBy effect: consuming Effect, _ visit: borrowing (LocalID) -> Void) {
        switch effect {
        // An access reaches its place until it ends.
        case .use(let id),
            .end(let id):
            guard let access = accesses[id] else {
                preconditionFailure("an access must begin before it can be used")
            }
            forEachLocal(holding: access.place, visit)

        // An effect that names a place uses what holds it. A dependence marks the value its place holds, which must be
        // alive to hold it.
        case .read,
            .move,
            .moveNext,
            .store,
            .begin,
            .depend,
            .destroy:
            guard let place = effect.place else {
                preconditionFailure("an effect on a place names it")
            }
            forEachLocal(holding: place, visit)

        // So does one that takes a place's old value, and it uses the temporary that holds the value from then on.
        case .displace(let place, let temporary):
            forEachLocal(holding: place, visit)
            visit(temporary)

        // A local kept in use is alive, as one that is read is.
        case .keepInUse(let local):
            forEachLocal(holding: Place(root: .local(local)), visit)

        // So is one whose value another target's run still has as it leaves.
        case .leaveOnOtherTarget(let path):
            for place in path.handedOn + path.destroyed {
                forEachLocal(holding: place, visit)
            }

        case .declare,
            .retire,
            .exit:
            break
        }
    }

    /// Lends `visit` the local that `place` lies in, where it lies in one, and each that may hold the place a reference
    /// names, where `place` is the reference itself or lies in what it names.
    private func forEachLocal(holding place: borrowing Place, _ visit: borrowing (LocalID) -> Void) {
        // Visit the local the place starts from.
        let reference: LocalID
        switch place.root {
        case .local(let local):
            visit(local)
            reference = local
        case .referent(let holder):
            reference = holder
        case .pointee:
            return
        }

        // Visit those that a reference may lead to.
        for local in referentHolders[reference]?.locals ?? [] {
            visit(local)
        }
    }
}
