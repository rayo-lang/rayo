import RayoCheckedModule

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

/// A snapshot of the accesses begun in one body. Inserting ends or splitting edges preserves it.
public struct BodyAccesses {
    private var accesses: [AccessID: Access] = [:]
    /// Slots needed to index by access ID, including gaps.
    public private(set) var capacity = 0
    /// Locals whose addresses may remain in use after a call returns.
    public private(set) var addressedLocals: Set<LocalID> = []

    /// Where the place that each reference names may lie, for each that some path gives a place.
    private var referentHolders: [LocalID: PlaceHolders] = [:]

    /// Indexes every access begun in the body and records which locals have their addresses taken.
    public init(_ body: borrowing IRBody) {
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
        referentHolders = referentHolders(in: body)
        for place in addressedPlaces {
            addressedLocals.formUnion(holders(of: place).locals)
        }
    }

    /// Where `place` may lie. A reference may name a different place on each path that gives it one.
    public func holders(of place: borrowing Place) -> PlaceHolders {
        Self.holders(of: place, given: referentHolders)
    }

    /// Where `place` may lie, given where the place that each reference names may lie.
    private static func holders(
        of place: borrowing Place,
        given referentHolders: borrowing [LocalID: PlaceHolders]
    ) -> PlaceHolders {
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

    /// Where the place that each reference of `body` names may lie, found through the accesses it depends on.
    private func referentHolders(in body: borrowing IRBody) -> [LocalID: PlaceHolders] {
        // Gather the places each reference is given, which are one for each path that gives it one.
        var referents: [LocalID: [Place]] = [:]
        for block in body.blocks {
            for case .depend(let holder, let id) in block.statements {
                if let reference = holder.local, let access = accesses[id] {
                    referents[reference, default: []].append(access.place)
                }
            }
        }

        // The source declares a reference after any that leads to its place, so in the order of their IDs each finds
        // the holders of the one before it.
        var found: [LocalID: PlaceHolders] = [:]
        for (reference, places) in referents.sorted(by: { $0.key < $1.key }) {
            var holders = PlaceHolders()
            for place in places {
                if case .referent(let earlier) = place.root, earlier >= reference {
                    preconditionFailure("a reference names a place through one declared after it")
                }
                holders.formUnion(Self.holders(of: place, given: found))
            }
            found[reference] = holders
        }
        return found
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
            .depend:
            guard let place = effect.place else {
                preconditionFailure("an effect on a place names it")
            }
            forEachLocal(holding: place, visit)

        // A read on another target needs the local alive, as any read does.
        case .otherTargetRead(let local):
            forEachLocal(holding: Place(root: .local(local)), visit)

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
