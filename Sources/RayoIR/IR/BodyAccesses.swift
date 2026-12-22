import RayoCheckedModule

/// A snapshot of the accesses begun in one body. Inserting ends or splitting edges preserves it.
public struct BodyAccesses {
    private var accesses: [AccessID: Access] = [:]
    /// Slots needed to index by access ID, including gaps.
    public private(set) var capacity = 0
    /// Locals whose addresses may remain in use after a call returns.
    public private(set) var addressedLocals: Set<LocalID> = []

    /// The place that each pointer of a mutable match points to.
    private var matchedPlaces: [LocalID: Place] = [:]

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

        // Find those places' locals once every match pointer has its place.
        matchedPlaces = matchedPlaces(in: body)
        addressedLocals = Set(addressedPlaces.compactMap { local(holding: $0) })
    }

    /// The local whose storage holds `place`, following each pointer of a mutable match to the place it matched. A
    /// pointer from the source can point anywhere, so a place at its address has none.
    public func local(holding place: consuming Place) -> LocalID? {
        var place = place
        while case .pointee(let pointer) = place.root {
            guard let matched = matchedPlaces[pointer] else {
                return nil
            }
            place = matched
        }
        return place.local
    }

    /// The place that each match pointer of `body` points to, found through the access the pointer depends on. Grouped
    /// alternatives share a pointer, and point it to parts of one subject, so any of them leads to the same local.
    private func matchedPlaces(in body: borrowing IRBody) -> [LocalID: Place] {
        // Most bodies match nothing for change, so they need no walk.
        guard !body.mutableBindings.isEmpty else {
            return [:]
        }

        var places: [LocalID: Place] = [:]
        for block in body.blocks {
            for case .depend(let holder, let id) in block.statements {
                if let pointer = holder.local, body.mutableBindings[pointer] != nil {
                    places[pointer] = accesses[id]?.place
                }
            }
        }
        return places
    }

    /// The access begun with this ID, or `nil` if the body never begins it.
    public subscript(id: AccessID) -> Access? {
        accesses[id]
    }

    /// The local used directly by this effect. Each use or end must have a matching begin in the indexed body.
    public func local(usedBy effect: consuming Effect) -> LocalID? {
        switch effect {
        // An access reaches its place until it ends.
        case .use(let id),
            .end(let id):
            accessedLocal(of: id)
        // An effect that names a place uses the local that holds it. A dependence marks the value its place holds,
        // which must be alive to hold it.
        case .read,
            .move,
            .store,
            .begin,
            .depend:
            effect.place?.local
        // A read on another target needs the local alive, as any read does.
        case .otherTargetRead(let local):
            local
        case .declare,
            .retire,
            .exit:
            nil
        }
    }

    /// The local whose storage the access `id` reaches, which the body begins, or nil where it reaches the place at a
    /// pointer's address.
    private func accessedLocal(of id: borrowing AccessID) -> LocalID? {
        guard let access = accesses[id] else {
            preconditionFailure("an access must begin before it can be used")
        }
        return access.place.local
    }
}
