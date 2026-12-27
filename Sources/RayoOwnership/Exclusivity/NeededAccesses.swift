import RayoIR

/// The accesses that are live at a point, or at a later point of some path from it, before anything begins them again.
struct NeededAccesses: DataflowState {
    private(set) var ids: AccessSet

    var direction: DataflowDirection { .backward }

    /// The state at the end of a function that numbers its accesses below `accessCount`, after which none is live.
    init(accessCount: borrowing Int) {
        ids = AccessSet(count: accessCount)
    }

    func merged(with other: borrowing NeededAccesses) -> NeededAccesses {
        var merged = self
        merged.ids = ids.union(other.ids)
        return merged
    }

    /// Adds `access`, which is live here.
    mutating func insert(_ access: borrowing AccessID) {
        ids.insert(access)
    }

    /// Adds `accesses`, which are live here.
    mutating func formUnion(_ accesses: borrowing AccessSet) {
        ids = ids.union(accesses)
    }

    /// Only the start of an access changes what is needed. What is live at each point comes from outside the effects.
    mutating func apply(_ effect: consuming Effect, in function: borrowing Void) {
        if case .begin(let id, _) = effect {
            ids.remove(id)
        }
    }
}
