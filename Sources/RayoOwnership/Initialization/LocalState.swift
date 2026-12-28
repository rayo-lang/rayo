import RayoCheckedModule
import RayoIR
import RayoSource

/// What a local, and each place moved out of it, holds at a point of a function. Each place it is asked about lies in
/// the local.
struct LocalState: Equatable {
    /// What the local holds as a whole, apart from the places moved out of it.
    private(set) var whole: PlaceState
    /// What each place moved out of the local holds since, on the paths that reach the point. A place left out holds
    /// a value wherever the local does, so none here holds a value on every path.
    private var movedParts: [Place: PlaceState] = [:]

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
            movedParts = [:]
            return
        }

        // A move of a part takes the parts inside it too, so its own state stands for theirs.
        let state = movedParts[copy place] ?? .initialized
        forgetParts(inside: place)
        movedParts[place] = state.moved(at: range)
    }

    /// Ends the value of `place`, where it holds one, as a destruction does.
    mutating func destroy(_ place: borrowing Place) {
        // The whole local takes every part with it, and a part those inside it.
        guard !place.steps.isEmpty else {
            self = .declared
            return
        }
        forgetParts(inside: place)
        movedParts[copy place] = .declared
    }

    /// Gives `place` a value.
    mutating func assign(_ place: borrowing Place) {
        // A whole value replaces the local's, parts and all.
        guard !place.steps.isEmpty else {
            self = .initialized
            return
        }

        // A part's new value replaces the values of the parts inside it too.
        forgetParts(inside: place)
    }

    /// What `temporary` holds once it takes the value of `place`, and each place moved out of that.
    func value(of place: borrowing Place, takenInto temporary: borrowing LocalID) -> LocalState {
        var taken = LocalState(whole: state(of: place).state)
        for (part, state) in movedParts where part.steps.count > place.steps.count && place.mustContain(part) {
            let steps = Array(part.steps.dropFirst(place.steps.count))
            taken.movedParts[Place(root: .local(copy temporary), steps: steps)] = state
        }
        return taken
    }

    /// What a local holds where a path on which it holds `self` joins one on which it holds `other`.
    func joined(with other: borrowing LocalState) -> LocalState {
        var joined = LocalState(whole: whole.joined(with: other.whole))
        for place in Set(movedParts.keys).union(other.movedParts.keys) {
            joined.movedParts[place] = partState(of: place).joined(with: other.partState(of: place))
        }
        return joined
    }

    /// The local, or the place moved out of it, that is the nearest to hold `place`, or is `place`, and what it holds.
    func state(of place: borrowing Place) -> (holder: Place, state: PlaceState) {
        // Look for a part that was moved out, innermost first. Most locals gave up none.
        guard !movedParts.isEmpty else {
            return (Place(root: place.root), whole)
        }
        for length in stride(from: place.steps.count, to: 0, by: -1) {
            let holder = place.prefix(length)
            if let state = movedParts[holder] {
                return (holder, state)
            }
        }
        return (Place(root: place.root), whole)
    }

    /// The first part, in the order of its steps, that was moved out from inside `place` on some path, or nil where
    /// `place` holds all of its value wherever it holds one.
    func firstPart(movedFrom place: borrowing Place) -> Place? {
        movedPart(inside: place)?.place
    }

    /// A part that was moved out from inside `place` on every path, or nil where each path left every one there, or
    /// took another.
    func part(movedOnEveryPathFrom place: borrowing Place) -> Place? {
        movedParts.first { [place = copy place] part, state in
            part.steps.count > place.steps.count && place.mustContain(part) && !state.holdsValueOnSomePath
        }?.key
    }

    /// What `place`, a part of the local, holds. A part left out holds a value wherever what it lies in does, so it
    /// holds none where that holds none on any path.
    private func partState(of place: borrowing Place) -> PlaceState {
        let state = state(of: place).state
        return state.holdsValueOnSomePath && movedParts[copy place] == nil ? .initialized : state
    }

    /// Why the local, or one of the places that the first `depth` steps to `place` lead to, may hold no value, or nil
    /// where each holds one on every path.
    private func missingValue(onPathTo place: borrowing Place, through depth: borrowing Int) -> MissingValue? {
        // A local that may hold no value holds none of its parts either.
        guard whole.isInitialized else {
            return MissingValue(kind: .placeOrHolder, place: Place(root: place.root), state: whole)
        }

        // Step down the path, outermost first.
        for length in 0..<depth {
            let holder = place.prefix(length + 1)
            // The first part moved out on the way down is the one that leaves the place without its value.
            if let state = movedParts[holder] {
                return MissingValue(kind: .placeOrHolder, place: holder, state: state)
            }
        }
        return nil
    }

    /// The first part, in the order of its steps, that may have been moved out from inside `place`.
    private func movedPart(inside place: borrowing Place) -> MissingValue? {
        let inside = movedParts.filter { $0.key.steps.count > place.steps.count && place.mustContain($0.key) }
        // A place with no part moved out from inside it holds all of its value.
        guard let first = inside.min(by: { $0.key.steps.lexicographicallyPrecedes($1.key.steps) }) else {
            return nil
        }
        return MissingValue(kind: .insidePlace, place: first.key, state: first.value)
    }

    /// Forgets what `place` and each part inside it held, where a move or an assignment replaces it.
    private mutating func forgetParts(inside place: borrowing Place) {
        movedParts = movedParts.filter { !place.mustContain($0.key) }
    }
}
