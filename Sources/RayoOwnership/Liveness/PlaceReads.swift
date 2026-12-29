import RayoCheckedModule
import RayoIR

/// The later reads of one place: which of the values in it some code reads, whatever path leads to the read.
///
/// The reads of the place's parts form a tree by the steps that lead into them. Once some code reads all of the place,
/// only the parts that stores replace before that have reads of their own. So a read or a store changes only what lies
/// on its way, however many parts the place has. Copies share the reads that none of them changed.
struct PlaceReads: Equatable, Sendable {
    /// Whether some code reads all of each part that has no reads of its own.
    private var readsOtherParts = false
    /// The reads of the parts that have their own, by the step into each. Under `anyElement` lie those of an element at
    /// an index that a local holds, beside those of each element at an index the IR writes. A part may have reads of
    /// its own that are none.
    private var parts = SummarizedMap<PlaceStep, PlaceReads, SomeReads>()

    /// No reads.
    static var none: PlaceReads { PlaceReads() }
    /// A read of all of the place.
    static var whole: PlaceReads { PlaceReads(readsOtherParts: true) }

    /// Whether some read is of all of the place, which covers the reads of its parts.
    var isWhole: Bool { readsOtherParts && parts.isEmpty }
    /// Whether there are no reads.
    var isEmpty: Bool { !readsOtherParts && parts.summary?.areSome != true }

    /// The reads that these or `other` hold.
    func merged(with other: borrowing PlaceReads) -> PlaceReads {
        // A read of all of the place covers the other side's reads.
        if isWhole || other.isEmpty {
            return self
        }
        if other.isWhole || isEmpty {
            return copy other
        }

        // A part with reads of its own on one side only has all of it read where the other side reads the others.
        var merged = self
        merged.readsOtherParts = readsOtherParts || other.readsOtherParts
        merged.parts = parts.merged(
            with: other.parts,
            both: { $0.merged(with: $1) },
            onlyInFirst: other.readsOtherParts ? { step, _ in Self.ownReads(ofPartReadWhole: step) } : nil,
            onlyInSecond: readsOtherParts ? { step, _ in Self.ownReads(ofPartReadWhole: step) } : nil,
        )
        return merged
    }

    /// Whether some read already covers the value at `place`, whose first `depth` steps lead to this one.
    func cover(_ place: borrowing Place, enteredAt depth: consuming Int = 0) -> Bool {
        guard !isWhole, depth < place.steps.count else {
            return isWhole
        }
        return self[place.steps[depth]].cover(place, enteredAt: depth + 1)
    }

    /// Whether some read may reach the value that a store to `stored`, whose first `depth` steps lead to this place,
    /// leaves there.
    func reach(_ stored: borrowing Place, enteredAt depth: consuming Int = 0) -> Bool {
        // The reads of the stored place and of its parts all reach the value.
        guard !isWhole, !isEmpty, depth < stored.steps.count else {
            return !isEmpty
        }

        // Go on to the reads of each part that may overlap the next one on the way to the value.
        let step = stored.steps[depth]
        switch step {
        case .field,
            .discriminant:
            return self[step].reach(stored, enteredAt: depth + 1)

        // Different cases reuse the same bytes, so a read of any part of another case reaches the value.
        case .payload(let variant, _):
            return self[step].reach(stored, enteredAt: depth + 1) || parts.contains { part, _ in
                if case .payload(let other, _) = part {
                    other != variant
                } else {
                    false
                }
            }

        // An element at an index that a local holds may be any element. Where such an index leads to this array, a
        // read of its other elements counts as one of this element.
        case .element:
            return self[step].reach(stored, enteredAt: depth + 1)
                || parts[.anyElement]?.reach(stored, enteredAt: depth + 1) == true
                || readsOtherParts && !stored.prefix(depth).indexLocals.isEmpty
        case .elementAt:
            return readsOtherParts || parts.contains { $1.reach(stored, enteredAt: depth + 1) }
        }
    }

    /// Adds a read of the value at `place`, whose first `depth` steps lead to this one, every part of it included.
    mutating func addRead(of place: borrowing Place, enteredAt depth: consuming Int = 0) {
        guard depth < place.steps.count else {
            self = .whole
            return
        }

        // A read of all of the part covers the value.
        let step = place.steps[depth]
        var part = self[step]
        guard !part.isWhole else {
            return
        }
        part.addRead(of: place, enteredAt: depth + 1)
        parts.put(part, at: step.toRead)
    }

    /// Leaves what `stored`, whose first `depth` steps lead to this place and which steps into no element at an index
    /// that a local holds, held before a store to it unread by any code after the store.
    mutating func assign(
        _ stored: borrowing Place,
        enteredAt depth: consuming Int = 0,
        in places: borrowing PlaceTypes,
    ) {
        // The store replaces all of the values inside the stored place.
        guard !isEmpty, depth < stored.steps.count else {
            self = .none
            return
        }

        // A payload store preserves the active case and its other values. Inactive cases share these bytes.
        let step = stored.steps[depth]
        if isWhole, case .payload(let variant, _) = step {
            self = .none
            parts.put(.whole, at: .discriminant)
            for index in places.payload(of: variant, inEnumAt: stored.prefix(depth)).indices {
                parts.put(.whole, at: .payload(variant, index))
            }
        }

        // Only the reads of the part that the stored place lies in change.
        var part = self[step]
        part.assign(stored, enteredAt: depth + 1, in: places)
        setPart(part, at: step)

        // Once every part has reads of its own, the read of the others is of none.
        if readsOtherParts, UInt64(parts.count) == places.partCount(of: stored.prefix(depth)) {
            readsOtherParts = false
        }
        if isEmpty {
            self = .none
        }
    }

    /// The reads of the part that `step` leads to.
    private subscript(step: PlaceStep) -> PlaceReads {
        parts[step.toRead] ?? (readsOtherParts ? .whole : .none)
    }

    /// Has the part that `step` leads to be read as `reads` say.
    private mutating func setPart(_ reads: consuming PlaceReads, at step: borrowing PlaceStep) {
        if reads.isEmpty, !readsOtherParts {
            parts[copy step] = nil
        } else {
            parts.put(reads, at: copy step)
        }
    }

    /// The reads of its own that the part `step` leads to keeps once all of it is read. An element keeps none, and is
    /// read as the other elements are.
    private static func ownReads(ofPartReadWhole step: borrowing PlaceStep) -> PlaceReads? {
        if case .element = copy step {
            nil
        } else {
            .whole
        }
    }
}

/// Whether any of the parts of a place has some reads.
private struct SomeReads: MapSummary {
    let areSome: Bool

    init(of reads: borrowing PlaceReads) {
        areSome = !reads.isEmpty
    }

    func joined(with other: borrowing SomeReads) -> SomeReads {
        areSome ? self : copy other
    }
}

private extension PlaceTypes {
    /// The values that the case `variant` of the enum at `place` holds.
    func payload(of variant: borrowing EnumCaseID, inEnumAt place: borrowing Place) -> [PayloadValue] {
        guard case .named(.structure(let id)) = type(of: place), case .enumeration(let enumeration) = types[id] else {
            preconditionFailure("only an enum has a payload")
        }
        return enumeration.cases[variant.index].payload
    }

    /// How many parts the struct or the array at `place` has.
    func partCount(of place: borrowing Place) -> UInt64 {
        if case .array(let count, _) = type(of: place) {
            count
        } else {
            UInt64(fields(ofStructAt: place).count)
        }
    }
}

private extension PlaceStep {
    /// The step into an element at any index of its array. Code may store another index in a local before a read
    /// through it, so a read keeps no local, and one local stands for them all.
    static var anyElement: PlaceStep { .elementAt(LocalID(index: 0)) }

    /// The step that the reads of the part this one leads to lie under.
    var toRead: PlaceStep {
        if case .elementAt = self {
            .anyElement
        } else {
            self
        }
    }
}
