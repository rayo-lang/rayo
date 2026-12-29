import RayoIR

/// What an analysis holds for some of the parts of one value, by the steps that lead to each. The order of the steps
/// puts the parts inside a part right after it.
typealias PartMap<Value: Equatable & Sendable> = PersistentMap<[PlaceStep], Value>

extension SummarizedMap where Key == [PlaceStep] {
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

    /// Each part that the map holds something for inside the one that `steps` lead to, in the order of steps.
    func parts(inside steps: borrowing [PlaceStep]) -> [(steps: [PlaceStep], value: Value)] {
        entries(
            after: { [steps = copy steps] in !steps.lexicographicallyPrecedes($0) },
            while: { [steps = copy steps] in $0.starts(with: steps) },
        ).map { ($0.key, $0.value) }
    }
}

extension PlaceStep: PersistentKey {
    var rank: UInt64 { rank(after: 0) }

    /// This step's rank after steps whose rank is `rank`.
    fileprivate func rank(after rank: consuming UInt64) -> UInt64 {
        // Tell the kinds of steps apart, and the parts that each kind leads to.
        let (kind, index): (UInt64, UInt64) = switch self {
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

    func order(from other: borrowing PlaceStep) -> KeyOrder {
        // Most steps lead to fields and elements, whose indices are quick to compare.
        if case .field(let index) = self, case .field(let otherIndex) = copy other {
            return index == otherIndex ? .same : index < otherIndex ? .before : .after
        }
        if case .element(let index) = self, case .element(let otherIndex) = copy other {
            return index == otherIndex ? .same : index < otherIndex ? .before : .after
        }
        return self == other ? .same : self < other ? .before : .after
    }
}

/// The steps from a value to one of its parts.
extension [PlaceStep]: PersistentKey {
    var rank: UInt64 {
        reduce(0) { $1.rank(after: $0) }
    }

    func order(from other: borrowing [PlaceStep]) -> KeyOrder {
        // The first step at which the two part ways decides.
        for depth in 0..<Swift.min(count, other.count) {
            let order = self[depth].order(from: other[depth])
            if order != .same {
                return order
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
