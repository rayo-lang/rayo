import RayoCheckedModule
import RayoIR

/// The values that some code after a point destroys. Destroying a value is no use of it, but a `deinit` that then runs
/// may read its parts.
struct DestroyedValueState: DataflowState {
    /// The places destroyed later, each as if it were read whole there.
    private var destroyed: LiveReads

    var direction: DataflowDirection { .backward }

    /// The state at the end of `body`, after which no code destroys anything.
    init(endOf body: borrowing IRBody) {
        destroyed = LiveReads(in: body)
    }

    func merged(with other: borrowing DestroyedValueState) -> DestroyedValueState {
        var merged = self
        merged.destroyed = destroyed.merged(with: other.destroyed)
        return merged
    }

    /// Whether a `deinit` that runs later may read the value that a store to `place`, a part of a larger value, just
    /// before this state leaves there: some code destroys the place, and a value that it lies in declares one. `places`
    /// are those of the body that the state comes from.
    func deinitMayRead(_ place: borrowing Place, in places: borrowing PlaceTypes) -> Bool {
        destroyed.reach(place) && places.enteredTypes(by: place).contains { [types = places.types] in
            types.declaresDeinit($0)
        }
    }

    /// Takes the state across `effect`, an effect in the body of `places`.
    mutating func apply(_ effect: consuming Effect, in places: borrowing PlaceTypes) {
        switch effect {
        // The value that a store displaces is destroyed right after it.
        case .destroy(let place),
            .displace(let place, _):
            destroyed.addRead(of: place)

        case .store(let destination):
            destroyed.assign(destination.place, in: places)

        // A declaration starts its local's life, and gives a reference its place.
        case .declare(let local):
            destroyed.forget(.local(local))
            destroyed.forget(.referent(of: local))

        case .retire(let local):
            destroyed.forget(.local(local))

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
