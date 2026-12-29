import RayoCheckedModule
import RayoIR

/// The later reads of places inside an element at an index that a local holds, from one root. Such a read may be of any
/// element, so a store to one of them leaves its values live.
struct IndexedReads: Equatable {
    /// The places read, each with every part of it. A step of `anyElement` stands for one at any index.
    private var places = PlaceSet()

    /// Whether there are no reads.
    var isEmpty: Bool { places.isEmpty }

    /// The reads that these or `other` hold.
    func merged(with other: borrowing IndexedReads) -> IndexedReads {
        IndexedReads(places: places.union(other.places))
    }

    /// Whether some read already covers the value at `place`, a place inside an element at an index that a local holds.
    func cover(_ place: borrowing Place) -> Bool {
        places.contains(place.stepsToRead)
    }

    /// Whether some read may reach the value that a store to `stored` leaves there.
    func reach(_ stored: borrowing Place) -> Bool {
        places.reach(stored.steps)
    }

    /// Adds a read of the value at `place`, a place inside an element at an index that a local holds, every part of it
    /// included.
    mutating func addRead(of place: borrowing Place) {
        places.insert(place.stepsToRead)
    }

    /// Leaves what `stored`, a place at indices that the IR writes, held before a store to it unread by any code after
    /// the store.
    mutating func assign(_ stored: borrowing Place) {
        places.removeAll(from: stored.steps)
    }
}

/// The reads of the places in a set.
private extension PlaceSet {
    /// Whether some read may reach the value that a store to the place at `stored`, whose first `depth` steps may lead
    /// to this one, leaves there.
    func reach(_ stored: borrowing [PlaceStep], enteredAt depth: borrowing Int = 0) -> Bool {
        // A read of all of the place reaches it, and so do the reads of the parts of the stored place.
        guard !holdsPlace, depth < stored.count else {
            return !isEmpty
        }

        // Go on to the reads of each part that may overlap the next one on the way to the value.
        let step = stored[depth]
        switch step {
        case .field,
            .discriminant:
            return parts[step]?.reach(stored, enteredAt: depth + 1) ?? false

        // Different cases reuse the same bytes, so a read of any part of another case reaches the value.
        case .payload(let variant, _):
            return parts.contains { [stored = copy stored, depth = copy depth] next, places in
                if case .payload(let other, _) = next, other != variant {
                    true
                } else {
                    next == step && places.reach(stored, enteredAt: depth + 1)
                }
            }

        // A read at an index that a local holds may be of this element.
        case .element:
            for places in [parts[step], parts[.anyElement]].compactMap(\.self)
                where places.reach(stored, enteredAt: depth + 1) {
                return true
            }
            return false

        // The store may be to any element, the one of a read among them.
        case .elementAt:
            return parts.contains { [stored = copy stored, depth = copy depth] in
                $1.reach(stored, enteredAt: depth + 1)
            }
        }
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
