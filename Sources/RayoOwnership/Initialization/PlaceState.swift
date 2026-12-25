import RayoSource

/// What a local, or a field inside it, holds at a point of a function. On each path that reaches the point, the place
/// holds a value, holds none because nothing has assigned it since its local's declaration, or holds none because a
/// move took its value.
struct PlaceState: Equatable {
    var holdsValueOnSomePath: Bool
    var isUnassignedOnSomePath: Bool
    /// The ranges of the moves after which no assignment gives the place a value on some path to the point.
    /// Lowering gives each move a range of its own.
    var moves: Set<SourceLocation>

    static let initialized = PlaceState(holdsValueOnSomePath: true, isUnassignedOnSomePath: false, moves: [])
    static let declared = PlaceState(holdsValueOnSomePath: false, isUnassignedOnSomePath: true, moves: [])

    /// The state after the move at `range`, which takes the place's value on the paths where it holds one.
    func moved(at range: consuming SourceLocation) -> PlaceState {
        PlaceState(
            holdsValueOnSomePath: false,
            isUnassignedOnSomePath: isUnassignedOnSomePath,
            moves: holdsValueOnSomePath ? moves.union([range]) : moves
        )
    }

    /// Whether the place holds a value on every path.
    var isInitialized: Bool {
        !isUnassignedOnSomePath && moves.isEmpty
    }

    /// Whether a move took the place's value on every path, after an assignment gave it one.
    var isMovedOnEveryPath: Bool {
        !holdsValueOnSomePath && !isUnassignedOnSomePath
    }

    /// Whether an assignment has given the place a value on some path, though a move may have taken it since.
    var isAssignedOnSomePath: Bool {
        holdsValueOnSomePath || !moves.isEmpty
    }

    /// What a place holds where a path on which it holds `self` joins one on which it holds `other`.
    func joined(with other: borrowing PlaceState) -> PlaceState {
        PlaceState(
            holdsValueOnSomePath: holdsValueOnSomePath || other.holdsValueOnSomePath,
            isUnassignedOnSomePath: isUnassignedOnSomePath || other.isUnassignedOnSomePath,
            moves: moves.union(other.moves)
        )
    }
}
