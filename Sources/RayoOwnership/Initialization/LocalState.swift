import RayoCheckedModule
import RayoIR
import RayoSource

/// What a local, and each place moved out of it, holds at a point of a function. Each place it is asked about lies in
/// the local.
struct LocalState: Equatable {
    /// What the local holds as a whole, apart from the places moved out of it.
    private(set) var whole: PlaceState
    /// What each place moved out of the local holds since, on the paths that reach the point. A place left out holds
    /// a value wherever the local does, so none here holds a value on every path. A function may move out or destroy
    /// each of a wide struct's fields one by one, so no change goes through them all.
    private var movedParts = PartMap<PlaceState>()

    static let initialized = LocalState(whole: .initialized)
    static let declared = LocalState(whole: .declared)

    private init(whole: consuming PlaceState) {
        self.whole = whole
    }

    /// Why a use of `place` may find no value there, or nil where it finds one on every path.
    func missingValue(forUseOf place: borrowing Place) -> MissingValue? {
        missingValue(onPathTo: place, through: place.steps.count) ?? movedPart(inside: place)
    }

    /// Why a store to `place`, a part of the local, may find no value around it, which the store needs to change part
    /// of, or nil where it finds one on every path.
    func missingValue(forStoreTo place: borrowing Place) -> MissingValue? {
        missingValue(onPathTo: place, through: place.steps.count - 1)
    }

    /// Takes the value of `place`.
    mutating func move(_ place: consuming Place, at range: consuming SourceLocation) {
        // A move of the whole local takes every part with it.
        guard !place.steps.isEmpty else {
            whole = whole.moved(at: range)
            movedParts = PartMap()
            return
        }

        // A move of a part takes the parts inside it too, so its own state stands for theirs.
        let state = movedParts[place.steps] ?? .initialized
        movedParts.removeParts(from: place.steps)
        movedParts[place.steps] = state.moved(at: range)
    }

    /// Ends the value of `place`, where it holds one, as a destruction does.
    mutating func destroy(_ place: borrowing Place) {
        // The whole local takes every part with it, and a part those inside it.
        guard !place.steps.isEmpty else {
            self = .declared
            return
        }
        movedParts.removeParts(from: place.steps)
        movedParts[place.steps] = .declared
    }

    /// Gives `place` a value.
    mutating func assign(_ place: borrowing Place) {
        // A whole value replaces the local's, parts and all.
        guard !place.steps.isEmpty else {
            self = .initialized
            return
        }

        // A part's new value replaces the values of the parts inside it too.
        movedParts.removeParts(from: place.steps)
    }

    /// What a temporary holds once it takes the value of `place`, and each place moved out of that.
    func valueTaken(from place: borrowing Place) -> LocalState {
        var taken = LocalState(whole: state(of: place).state)
        for (steps, state) in movedParts.parts(inside: place.steps) {
            taken.movedParts[Array(steps.dropFirst(place.steps.count))] = state
        }
        return taken
    }

    /// What a local holds where a path on which it holds `self` joins one on which it holds `other`.
    func joined(with other: borrowing LocalState) -> LocalState {
        var joined = LocalState(whole: whole.joined(with: other.whole))
        joined.movedParts = movedParts.merged(
            with: other.movedParts,
            both: { $0.joined(with: $1) },
            onlyInFirst: { [other = copy other] steps, state in state.joined(with: other.stateOfWholePart(at: steps)) },
            onlyInSecond: { steps, state in stateOfWholePart(at: steps).joined(with: state) },
        )
        return joined
    }

    /// The local, or the place moved out of it, that is the nearest to hold `place`, or is `place`, and what it holds.
    func state(of place: borrowing Place) -> (holder: Place, state: PlaceState) {
        // Look for a part that was moved out, innermost first. Most locals gave up none.
        guard !movedParts.isEmpty else {
            return (Place(root: place.root), whole)
        }
        guard let (length, state) = nearestMovedPart(holding: place.steps) else {
            return (Place(root: place.root), whole)
        }
        return (place.prefix(length), state)
    }

    /// The first part, in the order of its steps, that was moved out from inside `place` on some path, or nil where
    /// `place` holds all of its value wherever it holds one.
    func firstPart(movedFrom place: borrowing Place) -> Place? {
        movedParts.firstPart(inside: place.steps).map { [root = place.root] in Place(root: root, steps: $0.steps) }
    }

    /// A part that was moved out from inside `place` on every path, or nil where each path left every one there, or
    /// took another.
    func part(movedOnEveryPathFrom place: borrowing Place) -> Place? {
        movedParts.parts(inside: place.steps).first { !$0.value.holdsValueOnSomePath }.map { [root = place.root] in
            Place(root: root, steps: $0.steps)
        }
    }

    /// The nearest place moved out of the local to hold the one that `steps` lead to, or to be it, as the count of the
    /// steps that lead there, and what it holds. Nil where none was moved out.
    private func nearestMovedPart(holding steps: borrowing [PlaceStep]) -> (length: Int, state: PlaceState)? {
        for length in stride(from: steps.count, to: 0, by: -1) {
            if let state = movedParts[Array(steps[..<length])] {
                return (length, state)
            }
        }
        return nil
    }

    /// What the part that `steps` lead to holds, where it wasn't moved out itself. It holds a value wherever what it
    /// lies in does, so it holds none where that holds none on any path.
    private func stateOfWholePart(at steps: borrowing [PlaceStep]) -> PlaceState {
        let state = nearestMovedPart(holding: steps)?.state ?? whole
        return state.holdsValueOnSomePath ? .initialized : state
    }

    /// Why the local, or one of the places that the first `depth` steps to `place` lead to, may hold no value, or nil
    /// where each holds one on every path.
    private func missingValue(onPathTo place: borrowing Place, through depth: borrowing Int) -> MissingValue? {
        // A local that may hold no value holds none of its parts either.
        guard whole.isInitialized else {
            return MissingValue(kind: .placeOrHolder, place: Place(root: place.root), state: whole)
        }

        // Step down the path, outermost first.
        for length in 0..<depth where !movedParts.isEmpty {
            // The first part moved out on the way down is the one that leaves the place without its value.
            if let state = movedParts[Array(place.steps.prefix(length + 1))] {
                return MissingValue(kind: .placeOrHolder, place: place.prefix(length + 1), state: state)
            }
        }
        return nil
    }

    /// The first part, in the order of its steps, that may have been moved out from inside `place`.
    private func movedPart(inside place: borrowing Place) -> MissingValue? {
        // A place with no part moved out from inside it holds all of its value.
        guard let first = movedParts.firstPart(inside: place.steps) else {
            return nil
        }
        return MissingValue(kind: .insidePlace, place: Place(root: place.root, steps: first.steps), state: first.value)
    }
}
