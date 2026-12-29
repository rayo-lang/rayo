import RayoCheckedModule
import RayoIR

/// The locals that some path to a point has lent, whole or a part inside, to a call that may keep the address, since a
/// declaration last started their lives. Code may reach such a local's memory through a pointer from there on, which
/// the compiler doesn't track.
struct AddressedLocalState: DataflowState {
    private var locals: LocalSet

    var direction: DataflowDirection { .forward }

    /// The state on entry to `body`, where no path has lent any local yet.
    init(entering body: borrowing IRBody) {
        locals = LocalSet(count: body.locals.count)
    }

    func merged(with other: borrowing AddressedLocalState) -> AddressedLocalState {
        var merged = self
        merged.locals = locals.union(other.locals)
        return merged
    }

    /// Whether some path to the point has lent `local` to a call that may keep the address.
    func contains(_ local: borrowing LocalID) -> Bool {
        locals.contains(local)
    }

    mutating func apply(_ effect: consuming Effect, in accesses: borrowing BodyAccesses) {
        switch effect {
        case .begin(_, let access) where access.isAddressed:
            for local in accesses.holders(of: access.place).locals {
                locals.insert(local)
            }
        // A declaration starts its local's life again, which no pointer to an earlier life reaches.
        case .declare(let local):
            locals.remove(local)
        case .read,
            .move,
            .moveNext,
            .store,
            .begin,
            .use,
            .end,
            .depend,
            .retire,
            .exit,
            .keepInUse,
            .leaveOnOtherTarget,
            .destroy,
            .displace:
            break
        }
    }
}
