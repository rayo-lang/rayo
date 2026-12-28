import RayoIR

/// What an analysis holds for some of the parts of one value, by the steps that lead to each. The order of the steps
/// puts the parts inside a part right after it.
typealias PartMap<Value: Equatable & Sendable> = PersistentMap<[PlaceStep], Value>

extension PersistentMap where Key == [PlaceStep] {
    /// Forgets the part that `steps` lead to, and each part inside it.
    mutating func removeParts(from steps: borrowing [PlaceStep]) {
        removeAll(
            after: { [steps = copy steps] in $0.lexicographicallyPrecedes(steps) },
            while: { [steps = copy steps] in $0.starts(with: steps) },
        )
    }

    /// The first part, in the order of steps, that the map holds something for inside the one that `steps` lead to.
    func firstPart(inside steps: borrowing [PlaceStep]) -> (steps: [PlaceStep], value: Value)? {
        // The first part after the one that `steps` lead to lies inside it, or no part does.
        let next = first { [steps = copy steps] in steps.lexicographicallyPrecedes($0) }
        guard let next, next.key.starts(with: steps) else {
            return nil
        }
        return (next.key, next.value)
    }

    /// The first step after `last`, or the first of all where that is nil, that leads from the place `steps` lead to
    /// on to some part that the map holds something for.
    func step(leadingOnFrom steps: borrowing [PlaceStep], after last: consuming PlaceStep?) -> PlaceStep? {
        // The parts that `last` leads to lie together, right after the place it leads to.
        let passed = copy steps + (last.map { [$0] } ?? [])
        let next = first { [isStart = last == nil] in
            passed.lexicographicallyPrecedes($0) && (isStart || !$0.starts(with: passed))
        }
        guard let next, next.key.starts(with: steps) else {
            return nil
        }
        return next.key[steps.count]
    }

    /// Each part that the map holds something for inside the one that `steps` lead to, in the order of steps.
    func parts(inside steps: borrowing [PlaceStep]) -> [(steps: [PlaceStep], value: Value)] {
        entries(
            after: { [steps = copy steps] in !steps.lexicographicallyPrecedes($0) },
            while: { [steps = copy steps] in $0.starts(with: steps) },
        ).map { ($0.key, $0.value) }
    }
}

/// The steps from a value to one of its parts.
extension [PlaceStep]: PersistentKey {
    var rank: UInt64 {
        reduce(0) { rank, step in
            // Tell the kinds of steps apart, and the parts that each kind leads to.
            let (kind, index): (UInt64, UInt64) = switch step {
            case .field(let index):
                (1, UInt64(index))
            case .discriminant:
                (2, 0)
            case .payload(let variant, let position):
                (3, UInt64(variant.index) << 32 ^ UInt64(position))
            case .element(let index):
                (4, index)
            case .elementAt(let local):
                (5, UInt64(local.index))
            }
            return rank.mixed(with: index, kind: kind)
        }
    }

    func order(from other: borrowing [PlaceStep]) -> KeyOrder {
        // The first step at which the two part ways decides. Most lead to fields, whose indices are quick to compare.
        for depth in 0..<Swift.min(count, other.count) {
            if case .field(let index) = self[depth], case .field(let otherIndex) = other[depth] {
                guard index == otherIndex else {
                    return index < otherIndex ? .before : .after
                }
            } else if self[depth] != other[depth] {
                return self[depth] < other[depth] ? .before : .after
            }
        }

        // A part comes right before those inside it.
        return if count == other.count {
            .same
        } else {
            count < other.count ? .before : .after
        }
    }
}
