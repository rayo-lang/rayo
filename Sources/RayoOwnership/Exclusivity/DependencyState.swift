import RayoCheckedModule
import RayoIR

/// The accesses that the value each local holds depends on at a point, and those that each access depends on through
/// the place it reaches.
///
/// A value comes to depend on an access only where a dependence says so. A value stored anew depends on nothing, since
/// a value the IR computes, copies or moves carries no dependence of its own: a reference is its one source, and it
/// can't be moved.
struct DependencyState: DataflowState {
    /// The accesses each local's value depends on, indexed by `LocalID`, wherever in the local the value lies. Blocks
    /// change few locals, so their states share the rest.
    private var localDependencies: PersistentArray<Set<AccessID>>
    /// The accesses each access depends on, indexed by `AccessID`: those its place's value depended on as it began.
    private var accessDependencies: PersistentArray<Set<AccessID>>

    var direction: DataflowDirection { .forward }

    /// The state on entry to `body`, which numbers its accesses below `accessCount`. No value depends on an access
    /// there, since none has begun.
    init(entering body: borrowing IRBody, accessCount: borrowing Int) {
        localDependencies = PersistentArray(Array(repeating: [], count: body.locals.count))
        accessDependencies = PersistentArray(Array(repeating: [], count: accessCount))
    }

    func merged(with other: borrowing DependencyState) -> DependencyState {
        var merged = self
        merged.localDependencies = localDependencies.merged(with: other.localDependencies) { $0.union($1) }
        merged.accessDependencies = accessDependencies.merged(with: other.accessDependencies) { $0.union($1) }
        return merged
    }

    /// The accesses that the value `local` holds depends on.
    func dependencies(of local: borrowing LocalID) -> Set<AccessID> {
        localDependencies[local.index]
    }

    /// The accesses that `access` depends on.
    func dependencies(of access: borrowing AccessID) -> Set<AccessID> {
        accessDependencies[access.index]
    }

    /// The locals whose values, and the accesses that, depend on other accesses here than in `other`, a state in the
    /// same function.
    func dependents(differingFrom other: borrowing DependencyState) -> (locals: [LocalID], accesses: [AccessID]) {
        let locals = localDependencies.indices(differingFrom: other.localDependencies)
        let accesses = accessDependencies.indices(differingFrom: other.accessDependencies)
        return (locals.map(LocalID.init(index:)), accesses.map(AccessID.init(index:)))
    }

    mutating func apply(_ effect: consuming Effect, in function: borrowing Void) {
        switch effect {
        // The value at the place now depends on the access too, and on what the access depends on.
        case .depend(let place, let id):
            guard let local = place.local else {
                preconditionFailure("only a reference depends on an access")
            }
            localDependencies[local.index].formUnion(dependencies(of: id).union([id]))

        // A reborrow through a reference keeps the access that the reference depends on alive.
        case .begin(let id, let access):
            accessDependencies[id.index] = dependencies(of: access.place.root.holder)

        // A value stored in a whole local replaces the old one and what it depended on; one stored in a part of it,
        // or at a pointer's address, leaves what the rest of the local's value depends on.
        case .store(let destination) where destination.place.steps.isEmpty:
            guard let local = destination.place.local else {
                break
            }
            localDependencies[local.index] = []

        // A declaration starts a local's life without a value, and a retirement ends it, so the local depends on
        // nothing.
        case .declare(let local),
            .retire(let local):
            localDependencies[local.index] = []

        case .read,
            .move,
            .moveNext,
            .store,
            .use,
            .end,
            .exit,
            .keepInUse,
            .leaveOnOtherTarget,
            .destroy,
            .displace:
            break
        }
    }
}
