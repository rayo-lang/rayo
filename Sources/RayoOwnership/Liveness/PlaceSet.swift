import RayoIR

/// Places inside one, as a tree by the steps that lead to them. A place and one of its parts may both be in the set.
/// Copies share what none of them changed.
struct PlaceSet: Equatable, Sendable {
    /// Whether the set holds the place that this tree lies under.
    private(set) var holdsPlace = false
    /// The sets of the places inside each part, none of them empty.
    private(set) var parts = PersistentMap<PlaceStep, PlaceSet>()

    var isEmpty: Bool { !holdsPlace && parts.isEmpty }

    /// Whether the set holds the place at `steps`, whose first `depth` lead to this one.
    func contains(_ steps: borrowing [PlaceStep], enteredAt depth: consuming Int = 0) -> Bool {
        guard depth < steps.count else {
            return holdsPlace
        }
        return parts[steps[depth]]?.contains(steps, enteredAt: depth + 1) ?? false
    }

    /// Adds the place at `steps`, whose first `depth` lead to this one.
    mutating func insert(_ steps: borrowing [PlaceStep], enteredAt depth: consuming Int = 0) {
        guard depth < steps.count else {
            holdsPlace = true
            return
        }
        change(at: steps[depth]) { [steps = copy steps] in $0.insert(steps, enteredAt: depth + 1) }
    }

    /// Takes out the place at `steps`, whose first `depth` lead to this one, and each place inside it.
    mutating func removeAll(from steps: borrowing [PlaceStep], enteredAt depth: consuming Int = 0) {
        guard depth < steps.count else {
            self = PlaceSet()
            return
        }
        if parts[steps[depth]] != nil {
            change(at: steps[depth]) { [steps = copy steps] in $0.removeAll(from: steps, enteredAt: depth + 1) }
        }
    }

    /// Makes `change` to the places inside the part that `step` leads to.
    private mutating func change(at step: borrowing PlaceStep, _ change: borrowing (inout PlaceSet) -> Void) {
        var part = parts[copy step] ?? PlaceSet()
        change(&part)
        parts[copy step] = part.isEmpty ? nil : part
    }

    /// The places in this set or in `other`.
    func union(_ other: borrowing PlaceSet) -> PlaceSet {
        var union = self
        union.holdsPlace = holdsPlace || other.holdsPlace
        union.parts = parts.merged(with: other.parts) { $0.union($1) }
        return union
    }
}
