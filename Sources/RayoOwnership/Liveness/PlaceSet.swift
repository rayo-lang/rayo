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

    /// Takes out the place at `steps`, whose first `depth` lead to this one.
    mutating func remove(_ steps: borrowing [PlaceStep], enteredAt depth: consuming Int = 0) {
        guard depth < steps.count else {
            holdsPlace = false
            return
        }
        change(at: steps[depth]) { [steps = copy steps] in $0.remove(steps, enteredAt: depth + 1) }
    }

    /// Makes `change` to the places inside the part that `step` leads to.
    mutating func change(at step: borrowing PlaceStep, _ change: borrowing (inout PlaceSet) -> Void) {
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

    /// The places in both this set and `other`.
    func intersection(_ other: borrowing PlaceSet) -> PlaceSet {
        var intersection = self
        intersection.holdsPlace = holdsPlace && other.holdsPlace
        intersection.parts = parts.common(with: other.parts) { first, second in
            let both = first.intersection(second)
            return both.isEmpty ? nil : both
        }
        return intersection
    }

    /// The places in this set but not in `other`.
    func subtracting(_ other: borrowing PlaceSet) -> PlaceSet {
        var rest = self
        rest.holdsPlace = holdsPlace && !other.holdsPlace
        rest.parts = parts.subtracting(other.parts) { first, second in
            let rest = first.subtracting(second)
            return rest.isEmpty ? nil : rest
        }
        return rest
    }

    /// Where the first place of this set, in the order of steps and with each place before its parts, comes from the
    /// first of `other`. Neither set is empty.
    func order(from other: borrowing PlaceSet) -> KeyOrder {
        if holdsPlace || other.holdsPlace {
            return holdsPlace && other.holdsPlace ? .same : holdsPlace ? .before : .after
        }
        guard let first = parts.first, let second = other.parts.first else {
            preconditionFailure("only a set that holds a place has a first one")
        }
        let order = first.key.order(from: second.key)
        return order == .same ? first.value.order(from: second.value) : order
    }
}
