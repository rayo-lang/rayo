import RayoCheckedModule
import RayoIR

/// The later reads of places inside an element at an index that a local holds, from one root. Such a read may be of any
/// element, so it reaches a value unless stores after the value's own replace that place in each element it may be in.
///
/// A read is held once, however many elements stores replace, in a group of the reads that have the same places
/// replaced before them. A store goes through the groups, which are few, since a read joins one in which nothing it
/// reads is replaced. Only stores to ever new elements between reads of ever new parts keep the reads apart, or have
/// each look through all the elements, so checking those costs the square of their number.
struct IndexedReads: Equatable {
    /// The groups, in the order of their first places. No place is in two, and no two have the same places replaced.
    private var groups: [ReadGroup] = []

    /// Whether there are no reads.
    var isEmpty: Bool { groups.isEmpty }

    /// The reads that these or `other` hold.
    func merged(with other: borrowing IndexedReads) -> IndexedReads {
        // A side that holds the same, or nothing, adds nothing.
        guard !other.isEmpty, self != other else {
            return self
        }
        guard !isEmpty else {
            return copy other
        }

        // Most groups hold the same reads on both sides, and only what stores replaced differs.
        var merged: [ReadGroup] = []
        var (rest, otherRest) = (groups[...], other.groups[...])
        var (unmatched, otherUnmatched): ([ReadGroup], [ReadGroup]) = ([], [])
        while let group = rest.first, let otherGroup = otherRest.first {
            let order = group.places.order(from: otherGroup.places)
            if order != .after {
                rest.removeFirst()
            }
            if order != .before {
                otherRest.removeFirst()
            }
            if order == .same, group.places == otherGroup.places {
                merged.append(group.common(with: otherGroup, places: group.places))
                continue
            }
            if order != .after {
                unmatched.append(group)
            }
            if order != .before {
                otherUnmatched.append(otherGroup)
            }
        }
        unmatched += rest
        otherUnmatched += otherRest

        // A read that both sides hold in other groups has replaced what is replaced in both.
        for index in unmatched.indices {
            for otherIndex in otherUnmatched.indices {
                let shared = unmatched[index].places.intersection(otherUnmatched[otherIndex].places)
                if !shared.isEmpty {
                    merged.append(unmatched[index].common(with: otherUnmatched[otherIndex], places: shared))
                    unmatched[index].places = unmatched[index].places.subtracting(shared)
                    otherUnmatched[otherIndex].places = otherUnmatched[otherIndex].places.subtracting(shared)
                }
            }
        }

        // A read that only one side holds stays as it is there.
        return IndexedReads(joining: merged + unmatched + otherUnmatched)
    }

    /// Whether some read already covers the value at `place`, a place inside an element at an index that a local holds.
    func cover(_ place: borrowing Place) -> Bool {
        let steps = place.stepsToRead
        return groups.contains { $0.places.contains(steps) && !$0.replaced.overlap(steps) }
    }

    /// Whether some read may reach the value that a store to `stored` leaves there.
    func reach(_ stored: borrowing Place) -> Bool {
        groups.contains { [stored = copy stored] in $0.reach(stored.steps) }
    }

    /// Adds a read of the value at `place`, a place inside an element at an index that a local holds, every part of it
    /// included.
    mutating func addRead(of place: borrowing Place) {
        // A read that later code makes already goes on sharing all it shares.
        guard !cover(place) else {
            return
        }

        // The read covers the same one with something replaced.
        let steps = place.stepsToRead
        if let index = groups.firstIndex(where: { $0.places.contains(steps) }) {
            var group = groups.remove(at: index)
            group.places.remove(steps)
            insert(group)
        }

        // Join it to reads that nothing it reads is replaced for, where there are some.
        var group = ReadGroup()
        if let index = groups.firstIndex(where: { !$0.replaced.overlap(steps) }) {
            group = groups.remove(at: index)
        }
        group.places.insert(steps)
        insert(group)
    }

    /// Puts `group` in its place, unless it holds no reads.
    private mutating func insert(_ group: consuming ReadGroup) {
        guard !group.places.isEmpty else {
            return
        }
        var (low, high) = (0, groups.count)
        while low < high {
            let middle = (low + high) / 2
            if groups[middle].places.order(from: group.places) == .before {
                low = middle + 1
            } else {
                high = middle
            }
        }
        groups.insert(group, at: low)
    }

    /// Leaves what `stored`, a place at indices that the IR writes, held before a store to it unread by any code after
    /// the store.
    mutating func assign(_ stored: borrowing Place, in places: borrowing PlaceTypes) {
        // Only a group that loses reads may come to lie elsewhere among the others.
        var isChanged = false
        var isOrdered = true
        for index in groups.indices where groups[index].reach(stored.steps) {
            let reads = groups[index].places
            groups[index].replace(stored, in: places)
            isOrdered = isOrdered && groups[index].places == reads
            isChanged = true
        }
        if isChanged {
            self = IndexedReads(joining: groups, areOrdered: isOrdered)
        }
    }

    /// No reads.
    init() {}

    /// The reads of `groups`, no two of which hold the same place. `areOrdered` says whether they are known to come in
    /// their order.
    private init(joining groups: consuming [ReadGroup], areOrdered: Bool = false) {
        // Groups with the same places replaced become one. Most differ in how many those are, so look only at the
        // groups with as many, each of which leads to the one before it.
        var joined: [ReadGroup] = []
        var previous: [Int?] = []
        var last: [Int: Int] = Dictionary(minimumCapacity: groups.count)
        for group in groups where !group.places.isEmpty {
            let count = group.replaced.count
            var index = last[count]
            while let candidate = index, joined[candidate].replaced != group.replaced {
                index = previous[candidate]
            }
            if let index {
                joined[index].places = joined[index].places.union(group.places)
            } else {
                previous.append(last.updateValue(joined.count, forKey: count))
                joined.append(group)
            }
        }

        // A group that joins an earlier one leaves the order as it is.
        if !areOrdered {
            joined.sort { $0.places.order(from: $1.places) == .before }
        }
        self.groups = joined
    }
}

/// Reads of some places with the same places replaced before them.
private struct ReadGroup: Equatable {
    /// The places read, each with every part of it. A step of `anyElement` stands for one at any index.
    var places = PlaceSet()
    /// The places that stores replace before the reads.
    private(set) var replaced = ReplacedParts.none

    /// The reads of `places`, which this group and `other` both hold.
    func common(with other: borrowing ReadGroup, places: consuming PlaceSet) -> ReadGroup {
        ReadGroup(places: places, replaced: replaced.common(with: other.replaced))
    }

    /// Whether some read may reach the value that a store to the place at `stored` leaves there.
    func reach(_ stored: borrowing [PlaceStep]) -> Bool {
        places.reach(stored, replaced: replaced)
    }

    /// Replaces the value at `stored`, a place at indices that the IR writes, before the reads.
    mutating func replace(_ stored: borrowing Place, in types: borrowing PlaceTypes) {
        replaced.add(stored, in: types)
        places.removeReplaced(at: stored.steps, by: replaced)
    }
}

/// The reads of the places in a set, in which `replaced` says what stores replace first.
private extension PlaceSet {
    /// Whether some read may reach the value that a store to the place at `stored`, whose first `depth` steps may lead
    /// to this one, leaves there.
    func reach(
        _ stored: borrowing [PlaceStep],
        enteredAt depth: borrowing Int = 0,
        replaced: borrowing ReplacedParts,
    ) -> Bool {
        // A store that replaces the value first leaves nothing of it.
        guard !replaced.isWhole else {
            return false
        }

        // A read of all of the place reaches what isn't replaced.
        if holdsPlace, !replaced.cover(stored, enteredAt: copy depth) {
            return true
        }

        // The reads of the parts of the stored place all reach what isn't replaced in them.
        guard depth < stored.count else {
            return isSomeLeft(replaced: replaced)
        }

        // Go on to the reads of each part that may overlap the next one on the way to the value.
        let step = stored[depth]
        switch step {
        case .field,
            .discriminant:
            guard let places = parts[step] else {
                return false
            }
            return places.reach(stored, enteredAt: depth + 1, replaced: replaced.inPart(at: step))

        // Different cases reuse the same bytes, so a read of any part of another case reaches the value.
        case .payload(let variant, _):
            return parts.contains { [stored = copy stored, depth = copy depth, replaced = copy replaced] next, places in
                if case .payload(let other, _) = next, other != variant {
                    true
                } else {
                    next == step && places.reach(stored, enteredAt: depth + 1, replaced: replaced.inPart(at: step))
                }
            }

        // A read at an index that a local holds may be of this element.
        case .element:
            let inElement = replaced.inPart(at: step)
            for places in [parts[step], parts[.anyElement]].compactMap(\.self)
                where places.reach(stored, enteredAt: depth + 1, replaced: inElement) {
                return true
            }
            return false

        // The store may be to any element, the one of a read among them.
        case .elementAt:
            return parts.contains { [stored = copy stored, depth = copy depth, replaced = copy replaced] next, places in
                places.reach(stored, enteredAt: depth + 1, replaced: replaced.inReadPart(at: next))
            }
        }
    }

    /// Whether something that the reads read isn't replaced.
    private func isSomeLeft(replaced: borrowing ReplacedParts) -> Bool {
        guard !replaced.isWhole, !replaced.isEmpty, !holdsPlace else {
            return !replaced.isWhole && !isEmpty
        }
        // Where the reads are of more certain parts than have something replaced, some part has nothing replaced.
        let certainCount = parts.count - (parts[.anyElement] == nil ? 0 : 1)
        if certainCount > replaced.partCount {
            return true
        }
        return parts.contains { [replaced = copy replaced] step, places in
            places.isSomeLeft(replaced: replaced.inReadPart(at: step))
        }
    }

    /// Takes out the reads that a store to the place at `stored`, whose first `depth` steps may lead to this one,
    /// leaves nothing to read.
    mutating func removeReplaced(
        at stored: borrowing [PlaceStep],
        enteredAt depth: borrowing Int = 0,
        by replaced: borrowing ReplacedParts,
    ) {
        guard !replaced.isWhole else {
            self = PlaceSet()
            return
        }

        // Go on along the way to the stored place, or to each part of it in which something is replaced.
        guard !replaced.isEmpty else {
            return
        }
        let steps = depth < stored.count ? [stored[depth]] : parts.keys.filter { $0 != .anyElement }
        for step in steps where parts[step] != nil {
            change(at: step) { [stored = copy stored, depth = copy depth, replaced = copy replaced] in
                $0.removeReplaced(at: stored, enteredAt: depth + 1, by: replaced.inPart(at: step))
            }
        }

        // The store may be the last to one of the elements that a read at any index may be of.
        let inEveryElement = replaced.inEveryElement
        if !inEveryElement.isEmpty, parts[.anyElement] != nil {
            change(at: .anyElement) { [stored = copy stored, depth = copy depth] in
                $0.removeReplaced(at: stored, enteredAt: depth + 1, by: inEveryElement)
            }
        }
    }
}

private extension ReplacedParts {
    /// What is replaced in the part that `step`, a step of a read, leads to, whichever element it may be.
    func inReadPart(at step: borrowing PlaceStep) -> ReplacedParts {
        copy step == .anyElement ? inEveryElement : inPart(at: step)
    }
}

private extension Place {
    /// The steps to this place for a read. Code may store another index in a local before a read through it, so a read
    /// keeps no local.
    var stepsToRead: [PlaceStep] {
        steps.map { step in
            if case .elementAt = step {
                .anyElement
            } else {
                step
            }
        }
    }
}

private extension PlaceStep {
    /// The step into an element at any index of its array, for which one local stands.
    static var anyElement: PlaceStep { .elementAt(LocalID(index: 0)) }
}
