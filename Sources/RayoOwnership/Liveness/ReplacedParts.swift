import RayoIR

/// Which of the values in one place stores have replaced, at indices that the IR writes.
///
/// The replaced parts form a tree by the steps that lead into them, and a place whose every part is replaced is
/// replaced itself.
struct ReplacedParts: Equatable, Sendable {
    /// Whether all of the place is replaced.
    private(set) var isWhole = false
    /// The indices of the fields, or of the elements, that are replaced whole, where not all of the place is.
    private var wholeParts = SparseIndexSet()
    /// The other parts of the place in which something is replaced, by the step into each.
    private var parts = SummarizedMap<PlaceStep, ReplacedParts, ReplacedCount>()

    /// Nothing replaced.
    static var none: ReplacedParts { ReplacedParts() }
    /// All of the place replaced.
    static var whole: ReplacedParts { ReplacedParts(isWhole: true) }

    /// Whether nothing is replaced.
    var isEmpty: Bool { !isWhole && wholeParts.isEmpty && parts.isEmpty }
    /// How many places are replaced, each with all of its parts.
    var count: Int { isWhole ? 1 : wholeParts.count + (parts.summary?.count ?? 0) }
    /// In how many parts of the place something is replaced, where not all of it is.
    var partCount: Int { wholeParts.count + parts.count }

    /// What is replaced in the part that `step` leads to. An element at an index that a local holds may be any, so
    /// nothing counts as replaced in it.
    func inPart(at step: borrowing PlaceStep) -> ReplacedParts {
        if isWhole || step.index.map(wholeParts.contains) == true {
            return .whole
        }
        return parts[copy step] ?? .none
    }

    /// What is replaced both here and in `other`.
    func common(with other: borrowing ReplacedParts) -> ReplacedParts {
        if isWhole {
            return copy other
        }
        if other.isWhole || isEmpty {
            return self
        }

        // A part that is replaced whole on one side is replaced as far as it is on the other.
        var common = ReplacedParts()
        common.wholeParts = wholeParts.intersection(other.wholeParts)
        let both: (ReplacedParts, ReplacedParts) -> ReplacedParts? = { first, second in
            let both = first.common(with: second)
            return both.isEmpty ? nil : both
        }
        common.parts = if wholeParts.isEmpty, other.wholeParts.isEmpty {
            parts.common(with: other.parts, both: both)
        } else {
            parts.merged(
                with: other.parts,
                both: both,
                onlyInFirst: { [other = other.wholeParts] in $0.index.map(other.contains) == true ? $1 : nil },
                onlyInSecond: { [wholeParts] in $0.index.map(wholeParts.contains) == true ? $1 : nil },
            )
        }
        return common
    }

    /// Replaces the value at `stored`, a place at indices that the IR writes, whose first `depth` steps lead to this
    /// one.
    mutating func add(
        _ stored: borrowing Place,
        enteredAt depth: consuming Int = 0,
        in places: borrowing PlaceTypes,
    ) {
        // A store to all of the place replaces every part.
        guard !isWhole, depth < stored.steps.count else {
            self = .whole
            return
        }

        // Only the part that the stored place lies in changes.
        let step = stored.steps[depth]
        var part = inPart(at: step)
        guard !part.isWhole else {
            return
        }
        part.add(stored, enteredAt: depth + 1, in: places)

        // Hold the part by its index alone once it is replaced whole. An enum's parts are never all replaced, since no
        // store replaces its tag alone.
        if part.isWhole, let index = step.index {
            wholeParts.insert(index)
            parts[step] = nil
        } else {
            parts.put(part, at: step)
        }
        guard step.index != nil else {
            return
        }

        // The place is replaced whole with the last of its parts.
        if UInt64(wholeParts.count) == places.partCount(of: stored.prefix(depth)) {
            self = .whole
        }
    }

    /// Whether all of the place at `steps`, whose first `depth` lead to this one, is replaced. One inside an element at
    /// an index that a local holds is only where all of the array is.
    func cover(_ steps: borrowing [PlaceStep], enteredAt depth: consuming Int) -> Bool {
        guard !isEmpty, !isWhole, depth < steps.count else {
            return isWhole
        }
        return inPart(at: steps[depth]).cover(steps, enteredAt: depth + 1)
    }

    /// Whether something is replaced in the place at `steps`, whose first `depth` lead to this one, in some element
    /// that a step at an index that a local holds may lead to.
    func overlap(_ steps: borrowing [PlaceStep], enteredAt depth: consuming Int = 0) -> Bool {
        guard !isEmpty, !isWhole, depth < steps.count else {
            return !isEmpty
        }
        let step = steps[depth]
        if case .elementAt = step {
            return !wholeParts.isEmpty
                || parts.contains { [steps = copy steps] in $1.overlap(steps, enteredAt: depth + 1) }
        }
        return inPart(at: step).overlap(steps, enteredAt: depth + 1)
    }
}

/// How many places are replaced in some of the parts of one place together.
private struct ReplacedCount: MapSummary {
    private(set) var count: Int

    init(of part: borrowing ReplacedParts) {
        count = part.count
    }

    func joined(with other: borrowing ReplacedCount) -> ReplacedCount {
        var joined = self
        joined.count += other.count
        return joined
    }
}

private extension PlaceStep {
    /// The index of the field or of the element that the step leads into, or nil for any other step.
    var index: UInt64? {
        switch self {
        case .field(let index):
            UInt64(index)
        case .element(let index):
            index
        case .discriminant,
            .payload,
            .elementAt:
            nil
        }
    }
}
