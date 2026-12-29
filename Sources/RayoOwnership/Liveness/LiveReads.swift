import RayoCheckedModule
import RayoIR

/// Reads that some code makes later, at a point, whatever path led to it.
///
/// The reads lie by the root they start from, so that a store or a declaration changes only the reads of its own root,
/// and the states of a function's blocks share the rest.
struct LiveReads: Equatable {
    /// The reads of places in each local, indexed by `LocalID`.
    private var locals: PersistentArray<RootReads>
    /// The reads of places in what each reference names, indexed by the reference's `LocalID`; nil where they are the
    /// reads that a place left out has.
    private var referents: PersistentArray<RootReads?>
    /// The references whose own values some code reads later or keeps in use. Only a reference's value depends on an
    /// access.
    private(set) var usedReferences: NotedIDSet<LocalID>
    /// Whether each local is a reference, indexed by `LocalID`.
    private let isReference: [Bool]
    /// Whether some path from the point leaves the function, which ends every reference still in use. The place that a
    /// reference names is read whole from there on.
    private var leavesFunction = false

    /// No reads, in `body`.
    init(in body: borrowing IRBody) {
        locals = PersistentArray(Array(repeating: .none, count: body.locals.count))
        referents = PersistentArray(Array(repeating: nil, count: body.locals.count))
        usedReferences = NotedIDSet(count: body.locals.count)
        isReference = body.locals.map(\.isReference)
    }

    func merged(with other: borrowing LiveReads) -> LiveReads {
        // What one side reads of a local joins what the other does.
        var merged = self
        merged.leavesFunction = leavesFunction || other.leavesFunction
        merged.usedReferences = usedReferences.union(other.usedReferences)
        merged.locals = locals.merged(with: other.locals) { $0.merged(with: $1) }

        // Either side may leave out a place that a reference names and still read it.
        let (leaves, otherLeaves) = (leavesFunction, other.leavesFunction)
        merged.referents = referents.merged(with: other.referents) { reads, otherReads in
            // A place that one side reads whole is read whole, as one left out is once a side leaves the function.
            if (reads == nil && leaves) || (otherReads == nil && otherLeaves) {
                return nil
            }
            let both = (reads ?? .none).merged(with: otherReads ?? .none)
            return (leaves || otherLeaves ? both.isWhole : both.isEmpty) ? nil : both
        }
        return merged
    }

    /// Notes which references come to be used, and which no longer are, from here on.
    mutating func noteChanges() {
        usedReferences.noteChanges()
    }

    /// Whether some read may reach the value that a store to `place`, a place at no pointer's address, leaves there.
    func reach(_ place: borrowing Place) -> Bool {
        reads(from: place.root).reach(place)
    }

    /// Reads the place that each reference still in use names whole, as leaving the function does.
    mutating func leaveFunction() {
        leavesFunction = true
    }

    /// Adds a read of the value at `place`, every part of it included.
    mutating func addRead(of place: borrowing Place) {
        // A read that later code makes already leaves the state sharing all it shares.
        guard !reads(from: place.root).cover(place) else {
            return
        }
        change(place.root) { [place = copy place] in $0.addRead(of: place) }
    }

    /// Keeps `reference` in use, which reads neither its value nor the place it names.
    mutating func keepInUse(_ reference: consuming LocalID) {
        usedReferences.insert(reference)
    }

    /// Adds `reads`, those of the place that one branch gave a reference.
    mutating func add(_ reads: borrowing BranchReads) {
        for (root, added) in reads.byRoot {
            // Reads that later code makes already leave the state sharing all it shares.
            let known = self.reads(from: root)
            let merged = known.merged(with: added)
            if merged != known {
                change(root) { $0 = merged }
            }
        }
    }

    /// Forgets the reads from `root`, whose reads become those of a place left out.
    mutating func forget(_ root: consuming PlaceRoot) {
        switch root {
        case .local(let local):
            locals[local.index] = .none
            usedReferences.remove(local)
        case .referent(let reference):
            referents[reference.index] = nil
        case .pointee:
            break
        }
    }

    /// Leaves what `stored` held before a store to it unread by any code after the store.
    mutating func assign(_ stored: borrowing Place, in places: borrowing PlaceTypes) {
        // No code before the store uses the reference's new value.
        if case .local(let local) = stored.root, isReference[local.index] {
            usedReferences.remove(local)
        }
        guard reads(from: stored.root).areNarrowed(by: stored) else {
            return
        }
        change(stored.root) { $0.assign(stored, in: places) }
    }

    /// The later reads from `root`.
    private func reads(from root: consuming PlaceRoot) -> RootReads {
        switch root {
        case .local(let local):
            locals[local.index]
        // The place that a reference names is left out where nothing reads it, or where leaving the function does.
        case .referent(let reference):
            referents[reference.index] ?? (leavesFunction ? .whole : .none)
        case .pointee:
            .none
        }
    }

    /// Makes `change` to the later reads from `root`, where they lie, since they may be of many parts of one local. The
    /// state tracks no value at a pointer's address.
    private mutating func change(_ root: borrowing PlaceRoot, _ change: borrowing (inout RootReads) -> Void) {
        switch copy root {
        // Note whether code still uses a reference.
        case .local(let local):
            locals.change(at: local.index) { change(&$0) }
            guard isReference[local.index] else {
                break
            }
            if locals[local.index].isEmpty {
                usedReferences.remove(local)
            } else {
                usedReferences.insert(local)
            }

        // Leave out a place that is read as one left out is.
        case .referent(let reference):
            referents.change(at: reference.index) { [leavesFunction] kept in
                var reads = kept.take() ?? (leavesFunction ? .whole : .none)
                change(&reads)
                kept = (leavesFunction ? reads.isWhole : reads.isEmpty) ? nil : reads
            }

        case .pointee:
            break
        }
    }
}

/// Reads that some code makes later of the place that one branch gave a reference. They start from few roots.
struct BranchReads: Equatable {
    /// The reads from each root, and none for a root left out.
    private(set) var byRoot: [PlaceRoot: RootReads] = [:]

    func merged(with other: borrowing BranchReads) -> BranchReads {
        var merged = self
        merged.byRoot.merge(other.byRoot) { $0.merged(with: $1) }
        return merged
    }

    /// Whether some read may reach the value that a store to `place` leaves there.
    func reach(_ place: borrowing Place) -> Bool {
        byRoot[place.root]?.reach(place) ?? false
    }

    /// Whether adding a read of the value at `place` changes nothing.
    func cover(_ place: borrowing Place) -> Bool {
        byRoot[place.root]?.cover(place) ?? false
    }

    /// Adds a read of the value at `place`, every part of it included. The state tracks no value at a pointer's
    /// address.
    mutating func addRead(of place: consuming Place) {
        if case .pointee = place.root {
            return
        }
        byRoot[place.root, default: .none].addRead(of: place)
    }

    /// Forgets the reads from `root`.
    mutating func forget(_ root: borrowing PlaceRoot) {
        byRoot[copy root] = nil
    }

    /// Leaves what `stored` held before a store to it unread by any code after the store.
    mutating func assign(_ stored: borrowing Place, in places: borrowing PlaceTypes) {
        guard byRoot[stored.root]?.areNarrowed(by: stored) == true else {
            return
        }
        byRoot[stored.root]?.assign(stored, in: places)
    }
}

/// The later reads of the places from one root: those whose values some code reads, each but the elements that stores
/// replace before every read. Each place keeps one read, which stands for the reads on every path, so the reads grow
/// with the places a function names and not with its paths. Copies share the reads that none of them changed.
struct RootReads: Equatable {
    /// Whether some read is of all of the root, which covers the reads of its parts. Most locals are read so.
    private(set) var isWhole = false
    /// The other reads, by the steps from the root to the place each reads; none where the root is read whole. A read
    /// is of every part of its place but some elements of the array there, whose values stores replace before the
    /// read. The map holds the indices of those.
    private var partReads = PartMap<Set<UInt64>>()

    /// No reads.
    static var none: RootReads { RootReads() }
    /// A read of all of the root.
    static var whole: RootReads { RootReads(isWhole: true) }

    /// Whether there are no reads.
    var isEmpty: Bool { !isWhole && partReads.isEmpty }

    /// The reads that these or `other` hold.
    func merged(with other: borrowing RootReads) -> RootReads {
        // A read of all of the root covers the other side's reads.
        if isWhole || other.isWhole {
            return .whole
        }

        // An element stays skipped only where both skip it, since a store must replace it before each of two reads of
        // a place to leave its value unread.
        var merged = self
        merged.partReads = partReads.merged(with: other.partReads) { $0.intersection($1) }
        return merged.partReads[[]]?.isEmpty == true ? .whole : merged
    }

    /// Whether adding a read of the value at `place`, a place from the root, changes nothing.
    func cover(_ place: borrowing Place) -> Bool {
        isWhole || partReads[place.steps]?.isEmpty == true
    }

    /// Whether some read may reach the value that a store to `place`, a place from the root, leaves there.
    func reach(_ place: borrowing Place) -> Bool {
        isWhole || !partReads.isEmpty && reach(place.steps, through: [])
    }

    /// Whether some read may reach the value that a store to the place at `stored` leaves there, of the reads of the
    /// place at `start`, which may overlap one that holds the stored place, and of those of its parts.
    private func reach(_ stored: borrowing [PlaceStep], through start: borrowing [PlaceStep]) -> Bool {
        // A read of the place at `start` reaches the value, unless it skips the element that the value lies in.
        if let skipped = partReads[copy start], !skips(stored, in: start, but: skipped) {
            return true
        }

        // The reads of the parts of the stored place all reach it.
        guard start.count < stored.count else {
            return partReads.firstPart(inside: start) != nil
        }

        // Go on to the reads of each part that may overlap the next one on the way to the value.
        let step = stored[start.count]
        switch step {
        case .field,
            .discriminant:
            return reach(stored, through: copy start + [step])

        // Different cases reuse the same bytes, so a read of any part of another case reaches the value.
        case .payload(let variant, _):
            return readsPart(of: start, after: nil) { next in
                if case .payload(let other, _) = next, other != variant {
                    true
                } else {
                    next == step && reach(stored, through: copy start + [next])
                }
            }

        // An element at an index that a local holds may be any element, and comes after those at indices the IR writes.
        case .element:
            return reach(stored, through: copy start + [step])
                || readsPart(of: start, after: .element(.max)) { reach(stored, through: copy start + [$0]) }
        case .elementAt:
            return readsPart(of: start, after: nil) { reach(stored, through: copy start + [$0]) }
        }
    }

    /// Whether `matches` picks a step after `last`, or any step where that is nil, that leads from the place at `start`
    /// on to a read.
    private func readsPart(
        of start: borrowing [PlaceStep],
        after last: consuming PlaceStep?,
        where matches: borrowing (PlaceStep) -> Bool,
    ) -> Bool {
        while let next = partReads.step(leadingOnFrom: start, after: last) {
            if matches(next) {
                return true
            }
            last = next
        }
        return false
    }

    /// Whether a read of the place at `holder` that skips the elements `skipped` leaves out the place at `stored`, as
    /// one that lies in a skipped element.
    private func skips(
        _ stored: borrowing [PlaceStep],
        in holder: borrowing [PlaceStep],
        but skipped: borrowing Set<UInt64>,
    ) -> Bool {
        guard stored.count > holder.count, case .element(let index) = stored[holder.count] else {
            return false
        }
        return skipped.contains(index) && stored.starts(with: holder)
    }

    /// Adds a read of the value at `place`, a place from the root, every part of it included.
    mutating func addRead(of place: borrowing Place) {
        addRead(at: place.steps, skipping: [])
    }

    /// Adds a read of the place at `steps`, but for its elements at `skipped`.
    private mutating func addRead(at steps: borrowing [PlaceStep], skipping skipped: consuming Set<UInt64>) {
        // A read of all of the root covers the reads of its parts.
        guard !isWhole else {
            return
        }

        // A read of the same place already there comes to cover both, and skips only the elements that both skip.
        let both = if !skipped.isEmpty, let known = partReads[copy steps] {
            known.intersection(skipped)
        } else {
            skipped
        }
        if steps.isEmpty, both.isEmpty {
            self = .whole
        } else {
            partReads.put(both, at: copy steps)
        }
    }

    /// Whether a store to `stored`, a place from the root, may leave some of the values read unread.
    ///
    /// A store to an element at an index a local holds doesn't say which element it replaces, and a loop may store a
    /// new index in that local before the next read through it, so the store leaves every value live.
    func areNarrowed(by stored: borrowing Place) -> Bool {
        reach(stored) && stored.indexLocals.isEmpty
    }

    /// Leaves what `stored`, a place that narrows the reads, held before a store to it unread by any code after the
    /// store.
    mutating func assign(_ stored: borrowing Place, in places: borrowing PlaceTypes) {
        // A store to all of the root replaces every value.
        guard !stored.steps.isEmpty else {
            self = .none
            return
        }

        // A read of all of the root is one that a store to a part narrows.
        if isWhole {
            isWhole = false
            partReads[[]] = []
        }

        // The store replaces the place's value, and the values of the parts inside it.
        partReads.removeParts(from: stored.steps)
        narrowHolders(of: stored, in: places)
    }

    /// Narrows each live read of a place that holds `stored` inside it to the parts beside the path down to `stored`,
    /// at each level, since a store to `stored` leaves only their values for that read.
    private mutating func narrowHolders(of stored: borrowing Place, in places: borrowing PlaceTypes) {
        // A read that already skips the element `stored` lies in leaves it to a later store, and stays as it is.
        var holders: [(place: Place, skipped: Set<UInt64>)] = []
        for depth in stored.steps.indices {
            let holder = stored.prefix(depth)
            if let skipped = partReads[holder.steps], !skips(stored.steps, in: holder.steps, but: skipped) {
                holders.append((holder, skipped))
            }
        }

        // Every holder leaves before any narrowed read joins the read live at its place, since a holder still live
        // there would cover the elements the narrowed read skips.
        for holder in holders {
            partReads[holder.place.steps] = nil
        }

        // Each holder keeps what it reads beside the path, and so does each level below it, read whole until now.
        for holder in holders {
            let start = holder.place.steps.count
            keepParts(of: holder.place, skipping: holder.skipped, besides: stored.steps[start], in: places)
            for depth in (start + 1)..<stored.steps.count {
                keepParts(of: stored.prefix(depth), skipping: [], besides: stored.steps[depth], in: places)
            }
        }
    }

    /// Keeps live what a read of `place` reads, but for its elements at `skipped`, once a store replaces the part that
    /// `step` leads into.
    private mutating func keepParts(
        of place: borrowing Place,
        skipping skipped: consuming Set<UInt64>,
        besides step: consuming PlaceStep,
        in places: borrowing PlaceTypes,
    ) {
        switch places.type(of: place) {
        // An array stays one read that skips the replaced element, so the cost doesn't grow with its count. Once it
        // skips every element, it reads nothing.
        case .array(let count, _):
            guard case .element(let index) = step else {
                preconditionFailure("only a store at an index the IR writes narrows a read")
            }
            let narrowed = skipped.union([index])
            if narrowed.count < count {
                addRead(at: place.steps, skipping: narrowed)
            }

        case .named(.structure(let id)):
            switch places.types[id] {
            // A payload store preserves the active case and its other values. Inactive cases share these bytes.
            case .enumeration(let enumeration):
                guard case .payload(let variant, let position) = step else {
                    preconditionFailure("a match can only write the active payload")
                }
                addRead(of: place.appending(.discriminant))
                for index in enumeration.cases[variant.index].payload.indices where index != position {
                    addRead(of: place.appending(.payload(variant, index)))
                }

            // A struct's other fields stay live one by one.
            case .structure(let structure):
                for field in structure.fields.indices where PlaceStep.field(field) != step {
                    addRead(of: place.appending(.field(field)))
                }
            }

        // No step leads into any other value.
        case .scalar, .void, .pointer:
            preconditionFailure("a store replaces a part of a value that has none")
        }
    }
}
