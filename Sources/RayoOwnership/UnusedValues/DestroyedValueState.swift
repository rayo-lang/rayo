import RayoCheckedModule
import RayoIR

/// The values that some code after a point destroys. Destroying a value is no use of it, but a `deinit` that then runs
/// may read its parts.
struct DestroyedValueState: DataflowState {
    /// The places destroyed later, each as if it were read whole there, by how many steps lead to them. A store
    /// narrows a read to what it leaves, so the reads alone don't say which place was destroyed.
    private var destroyed: [LiveReads]
    /// The state of a depth at which no place is destroyed later.
    private let none: LiveReads

    var direction: DataflowDirection { .backward }

    /// The state at the end of `body`, after which no code destroys anything.
    init(endOf body: borrowing IRBody) {
        destroyed = []
        none = LiveReads(in: body)
    }

    func merged(with other: borrowing DestroyedValueState) -> DestroyedValueState {
        // A depth that only one side has is as that side has it.
        var merged = self
        for depth in other.destroyed.indices {
            if depth < destroyed.count {
                merged.destroyed[depth] = destroyed[depth].merged(with: other.destroyed[depth])
            } else {
                merged.destroyed.append(other.destroyed[depth])
            }
        }
        return merged
    }

    /// Whether a `deinit` that runs later may read the value that a store to `place`, a part of a larger value, just
    /// before this state leaves there: a value that it lies in declares one, and some code destroys that value, by
    /// itself or with one around it. `places` are those of the body that the state comes from.
    func deinitMayRead(_ place: borrowing Place, in places: borrowing PlaceTypes) -> Bool {
        // The innermost such value is destroyed whenever one around it is.
        let holder = places.enteredTypes(by: place).lastIndex { [types = places.types] in types.declaresDeinit($0) }
        guard let holder else {
            return false
        }
        return destroyed.prefix(holder + 1).contains { [place = copy place] in $0.reach(place) }
    }

    /// Takes the state across `effect`, an effect in the body of `places`.
    mutating func apply(_ effect: consuming Effect, in places: borrowing PlaceTypes) {
        switch effect {
        // The value that a store displaces is destroyed right after it.
        case .destroy(let place),
            .displace(let place, _):
            while destroyed.count <= place.steps.count {
                destroyed.append(none)
            }
            destroyed[place.steps.count].addRead(of: place)

        case .store(let destination):
            for depth in destroyed.indices {
                destroyed[depth].assign(destination.place, in: places)
            }

        // A declaration starts its local's life, and gives a reference its place.
        case .declare(let local):
            for depth in destroyed.indices {
                destroyed[depth].forget(.local(local))
                destroyed[depth].forget(.referent(of: local))
            }

        // A local that retires holds nothing that is destroyed after it.
        case .retire(let local):
            for depth in destroyed.indices {
                destroyed[depth].forget(.local(local))
            }

        case .read,
            .move,
            .moveNext,
            .begin,
            .use,
            .end,
            .depend,
            .exit,
            .keepInUse:
            break
        }
    }
}
