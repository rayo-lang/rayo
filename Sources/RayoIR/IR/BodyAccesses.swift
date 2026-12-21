import RayoCheckedModule

/// A snapshot of the accesses begun in one body. Inserting ends or splitting edges preserves it.
public struct BodyAccesses {
    private var accesses: [AccessID: Access] = [:]
    /// Slots needed to index by access ID, including gaps.
    public private(set) var capacity = 0
    /// Locals whose addresses may remain in use after a call returns.
    public private(set) var addressedLocals: Set<LocalID> = []

    /// Indexes every access begun in the body and records which locals have their addresses taken.
    public init(_ body: borrowing IRBody) {
        for block in body.blocks {
            for case .begin(let id, let access) in block.statements {
                accesses[id] = access
                capacity = max(capacity, id.index + 1)
                if access.isAddressed, let local = access.place.local {
                    addressedLocals.insert(local)
                }
            }
        }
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
