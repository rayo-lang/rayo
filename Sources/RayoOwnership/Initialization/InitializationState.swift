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

    /// The state on entry to `body`, where its function's parameters hold their arguments, and its other locals hold
    /// nothing yet.
    init(entering body: borrowing IRBody) {
        locals = PersistentArray(body.locals.map { $0.parameterConvention != nil ? .initialized : .declared })
    }

    func merged(with other: borrowing InitializationState) -> InitializationState {
        var merged = self
        merged.locals = locals.merged(with: other.locals) { $0.joined(with: $1) }
        return merged
    }

    var direction: DataflowDirection { .forward }

    mutating func apply(_ effect: consuming Effect, in function: borrowing Void) {
        apply(effect, use: { _, _, _ in }, store: { _, _ in })
    }

    /// Applies what `effect` does to the locals. On the way, it hands `use` the place that a read, a move or an access
    /// uses where it may hold no value, and the destination of a store where that lies inside a local that may not hold
    /// the rest of its value, and hands `store` the destination of a store where that is a whole local.
    mutating func apply(_ effect: consuming Effect, use: borrowing UseVisitor, store: borrowing StoreVisitor) {
        switch effect {
        // A read uses the place and leaves its value in it.
        case .read(let place, let range):
            visitUse(of: place, at: range, use: use)

        // A move uses the place and takes its value.
        case .move(let place, let range):
            visitUse(of: place, at: range, use: use)
            guard let local = place.local else {
                break
            }
            locals[local.index].move(place, at: range)

        // A loop's next element leaves an array whose value is the elements from the counter on, and the counter passes
        // the element. So the array still holds a whole value, which the next pass takes from or the loop's end drops.
        case .moveNext(let place, let range):
            visitUse(of: place, at: range, use: use)

        case .store(let destination):
            assign(destination, use: use, store: store)

        // An access uses its place, whose value it reads or changes, and leaves the value there.
        case .begin(_, let access):
            visitUse(of: access.place, at: access.range, use: use)

        // A declaration, or a retirement, leaves the local without a value, even one an earlier pass of a loop gave it.
        case .declare(let local),
            .retire(let local):
            locals[local.index] = .declared

        // Reaching a place through an access and ending one use only the value that the access's beginning used, a
        // dependence leaves its place's value as it is, and leaving the function uses none. Nor does a read on another
        // target, whose code may assign the local before it reads it.
        case .use,
            .end,
            .depend,
            .exit,
            .otherTargetRead:
            break
        }
    }

    /// Hands `store` the state of `destination` where it is a whole local or the whole place a reference names, or
    /// `use` what the part's store may miss around it, then gives the place a value. The compiler doesn't track what a
    /// pointer's address holds, so a store there hands on nothing.
    private mutating func assign(
        _ destination: borrowing Destination,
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
            // A store to a whole local gives it a value, whatever it held.
            store(destination, local.whole)
        } else if let missing = local.missingValue(forStoreTo: place) {
            // A store to a part changes part of a value that the local must already hold around it.
            use(place, destination.range, missing)
        }
        locals[id.index].assign(place)
    }

    /// Hands `use` the place that an effect uses, which the source names at `range`, where it may hold no value. The
    /// compiler doesn't track what a pointer's address holds, and a reference always names a place that holds a value,
    /// so a use of either hands on nothing.
    private func visitUse(of place: borrowing Place, at range: borrowing SourceLocation, use: borrowing UseVisitor) {
        // A place that holds its whole value on every path leaves nothing to hand on.
        guard let local = place.local, let missing = locals[local.index].missingValue(forUseOf: place) else {
            return
        }
        use(place, range, missing)
    }
}
