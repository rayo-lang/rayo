import RayoIR

/// Which of the values in one place stores have replaced, at indices that the IR writes.
///
/// The replaced parts form a tree by the steps that lead into them, and a place whose every part is replaced is
/// replaced itself. An array also keeps what is replaced in every element alike, so what a read of an element at any
/// index still reaches takes no walk through the elements.
struct ReplacedParts: Equatable, Sendable {
    /// Whether all of the place is replaced.
    private(set) var isWhole = false
    /// The indices of the fields, or of the elements, that are replaced whole, where not all of the place is.
    private var wholeParts = SparseIndexSet()
    /// The other parts of the place in which something is replaced, by the step into each.
    private var parts = SummarizedMap<PlaceStep, ReplacedPart, ReplacedAlike>()
    /// Whether something is replaced in each part that the place has.
    private var reachesEveryPart = false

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

    /// What is replaced in every element of the place, an array.
    var inEveryElement: ReplacedParts {
        if isWhole {
            return .whole
        }
        // An element that is replaced whole takes nothing from what the others have alike.
        return reachesEveryPart ? parts.summary?.inEach ?? .whole : .none
    }

    /// What is replaced in the part that `step`, which leads to one certain part, leads to.
    func inPart(at step: borrowing PlaceStep) -> ReplacedParts {
        if isWhole || step.index.map(wholeParts.contains) == true {
            return .whole
        }
        return parts[copy step]?.replaced ?? .none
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
        let both: (ReplacedPart, ReplacedPart) -> ReplacedPart? = { first, second in
            let both = first.replaced.common(with: second.replaced)
            return both.isEmpty ? nil : ReplacedPart(replaced: both, isElement: first.isElement)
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

        // Something is replaced in each part where it is in as many as a side that reaches each of them has.
        common.reachesEveryPart = reachesEveryPart && common.partCount == partCount
            || other.reachesEveryPart && common.partCount == other.partCount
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
        let isKnown = !part.isEmpty
        part.add(stored, enteredAt: depth + 1, in: places)

        // Hold the part by its index alone once it is replaced whole. An enum's parts are never all replaced, since no
        // store replaces its tag alone.
        if part.isWhole, let index = step.index {
            wholeParts.insert(index)
            parts[step] = nil
        } else if isKnown {
            let changed = ReplacedPart(replaced: part, isElement: step.isIntoElement)
            parts.replace(at: step, with: changed) { [stored = copy stored, places = copy places] old, changed, rest in
                old.adding(stored, enteredAt: depth + 1, changing: changed, besides: rest, in: places)
            }
        } else {
            parts.put(ReplacedPart(replaced: part, isElement: step.isIntoElement), at: step)
        }
        guard step.index != nil else {
            return
        }

        // The place is replaced whole with the last of its parts.
        let count = places.partCount(of: stored.prefix(depth))
        reachesEveryPart = UInt64(partCount) == count
        if UInt64(wholeParts.count) == count {
            self = .whole
        }
    }

    /// Whether these are a copy of `other` that nothing has changed. Two that aren't may still hold the same.
    func isCopy(of other: borrowing ReplacedParts) -> Bool {
        isWhole == other.isWhole && parts.isCopy(of: other.parts) && wholeParts == other.wholeParts
    }

    /// Whether all of the place at `steps`, whose first `depth` lead to this one, is replaced, whichever element a step
    /// at an index that a local holds leads to.
    func cover(_ steps: borrowing [PlaceStep], enteredAt depth: consuming Int) -> Bool {
        guard !isEmpty, !isWhole, depth < steps.count else {
            return isWhole
        }
        let step = steps[depth]
        let part = if case .elementAt = step {
            inEveryElement
        } else {
            inPart(at: step)
        }
        return part.cover(steps, enteredAt: depth + 1)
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
                || parts.contains { [steps = copy steps] in $1.replaced.overlap(steps, enteredAt: depth + 1) }
        }
        return inPart(at: step).overlap(steps, enteredAt: depth + 1)
    }
}

/// What is replaced in one part of a place.
private struct ReplacedPart: Equatable, Sendable {
    var replaced: ReplacedParts
    /// Whether the part is an element of an array.
    let isElement: Bool
}

/// What is replaced in some of the parts of one place together.
private struct ReplacedAlike: MapSummary {
    /// What is replaced in each of the parts, where they are elements of an array. The parts of any other place differ
    /// in type, so nothing is alike in them.
    private(set) var inEach: ReplacedParts
    /// How many places are replaced in all of the parts.
    private(set) var count: Int

    init(of part: borrowing ReplacedPart) {
        inEach = part.isElement ? part.replaced : .none
        count = part.replaced.count
    }

    /// What is replaced once a store to `stored`, a place whose first `depth` steps lead to one of the parts, comes to
    /// replace that place too. That changes what some of the parts come to as `changed` says, and `rest` says what the
    /// others do.
    func adding(
        _ stored: borrowing Place,
        enteredAt depth: Int,
        changing changed: (from: ReplacedAlike, to: ReplacedAlike),
        besides rest: [ReplacedAlike],
        in places: borrowing PlaceTypes,
    ) -> ReplacedAlike {
        var sum = self
        sum.count += changed.to.count - changed.from.count

        // Only what the store replaces may come to be replaced in each part, and it does where it is in all of them.
        let steps = stored.steps
        let now = changed.to.inEach
        let isInRest = rest.allSatisfy { $0.inEach.overlap(steps, enteredAt: depth) }
        guard isInRest, now.overlap(steps, enteredAt: depth) else {
            return sum
        }
        let coversRest = rest.allSatisfy { $0.inEach.cover(steps, enteredAt: depth) }
        if coversRest, inEach.isCopy(of: changed.from.inEach) {
            sum.inEach = now
        } else if coversRest, now.cover(steps, enteredAt: depth) {
            sum.inEach.add(stored, enteredAt: depth, in: places)
        } else {
            sum.inEach = rest.reduce(now) { $0.common(with: $1.inEach) }
        }
        return sum
    }

    func joined(with other: borrowing ReplacedAlike) -> ReplacedAlike {
        var joined = self
        joined.inEach = inEach.common(with: other.inEach)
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

    /// Whether the step leads into an element of an array.
    var isIntoElement: Bool {
        if case .element = self {
            true
        } else {
            false
        }
    }
}
