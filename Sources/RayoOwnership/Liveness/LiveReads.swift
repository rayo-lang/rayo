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
    /// The references whose own values some code reads later. Only a reference's value depends on an access.
    private(set) var readReferences: LocalSet
    /// Whether each local is a reference, indexed by `LocalID`.
    private let isReference: [Bool]
    /// Whether some path from the point leaves the function, which ends every reference still in use. The place that a
    /// reference names is read whole from there on.
    private var leavesFunction = false

    /// No reads, in `body`.
    init(in body: borrowing IRBody) {
        locals = PersistentArray(Array(repeating: .none, count: body.locals.count))
        referents = PersistentArray(Array(repeating: nil, count: body.locals.count))
        readReferences = LocalSet(count: body.locals.count)
        isReference = body.locals.map(\.isReference)
    }

    func merged(with other: borrowing LiveReads) -> LiveReads {
        // What one side reads of a local joins what the other does.
        var merged = self
        merged.leavesFunction = leavesFunction || other.leavesFunction
        merged.readReferences = readReferences.union(other.readReferences)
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

    /// Adds `reads`, those of the place that one branch gave a reference.
    mutating func add(_ reads: borrowing BranchReads) {
        for (root, added) in reads.byRoot where !self.reads(from: root).cover(added) {
            change(root) { $0.merge(added) }
        }
    }

    /// Forgets the reads from `root`, whose reads become those of a place left out.
    mutating func forget(_ root: consuming PlaceRoot) {
        switch root {
        case .local(let local):
            locals[local.index] = .none
            readReferences.remove(local)
        case .referent(let reference):
            referents[reference.index] = nil
        case .pointee:
            break
        }
    }

    /// Leaves what `stored` held before a store to it unread by any code after the store.
    mutating func assign(_ stored: borrowing Place, in places: borrowing PlaceTypes) {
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
        // Note whether a reference is still read.
        case .local(let local):
            locals.change(at: local.index) { change(&$0) }
            guard isReference[local.index] else {
                break
            }
            if locals[local.index].isEmpty {
                readReferences.remove(local)
            } else {
                readReferences.insert(local)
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
/// with the places a function names and not with its paths.
struct RootReads: Equatable {
    /// Whether some read is of all of the root, which covers the reads of its parts. Most locals are read so.
    private(set) var isWhole = false
    /// The other reads, by the place each reads; none where the root is read whole.
    private var parts: [Place: LiveRead] = [:]

    /// No reads.
    static var none: RootReads { RootReads() }
    /// A read of all of the root.
    static var whole: RootReads { RootReads(isWhole: true) }

    /// Whether there are no reads.
    var isEmpty: Bool { !isWhole && parts.isEmpty }

    func merged(with other: borrowing RootReads) -> RootReads {
        var merged = self
        merged.merge(other)
        return merged
    }

    /// Adds the reads that `other` holds.
    mutating func merge(_ other: borrowing RootReads) {
        // A read of all of the root covers the other side's reads.
        if isWhole || other.isWhole {
            self = .whole
            return
        }

        // Join the reads of the parts.
        for read in other.parts.values {
            add(read)
        }
    }

    /// Whether adding a read of the value at `place`, a place from the root, changes nothing.
    func cover(_ place: borrowing Place) -> Bool {
        isWhole || parts[copy place]?.skippedElements.isEmpty == true
    }

    /// Whether adding the reads that `other` holds changes nothing.
    func cover(_ other: borrowing RootReads) -> Bool {
        isWhole || !other.isWhole && other.parts.allSatisfy { place, read in
            parts[place]?.skippedElements.isSubset(of: read.skippedElements) == true
        }
    }

    /// Whether some read may reach the value that a store to `place`, a place from the root, leaves there.
    func reach(_ place: borrowing Place) -> Bool {
        isWhole || parts.values.contains { $0.mayReach(place) }
    }

    /// Adds a read of the value at `place`, a place from the root, every part of it included.
    mutating func addRead(of place: borrowing Place) {
        add(LiveRead(place: copy place))
    }

    /// Adds `incoming`, a read from the root.
    private mutating func add(_ incoming: consuming LiveRead) {
        // A read of all of the root covers the reads of its parts.
        let read = consume incoming
        guard !isWhole else {
            return
        }
        guard !read.place.steps.isEmpty || !read.skippedElements.isEmpty else {
            self = .whole
            return
        }

        // A read of the same place already there comes to cover both, and skips only the elements that both skip.
        guard var both = parts[read.place] else {
            parts[read.place] = read
            return
        }
        both.cover(read)
        if both.place.steps.isEmpty, both.skippedElements.isEmpty {
            self = .whole
        } else {
            parts[both.place] = both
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
            let whole = Place(root: stored.root)
            isWhole = false
            parts = [whole: LiveRead(place: whole)]
        }

        // The store replaces the place's value, and the values of the parts inside it.
        parts = parts.filter { !stored.mustContain($0.value.place) }
        narrowHolders(of: copy stored, of: places)
    }

    /// Narrows each live read of a place that holds `stored` inside it to the parts beside the path down to `stored`,
    /// at each level, since a store to `stored` leaves only their values for that read.
    private mutating func narrowHolders(of stored: consuming Place, of places: borrowing PlaceTypes) {
        // A read that already skips the element `stored` lies in leaves it to a later store, and stays as it is.
        let isHolder = { [stored = copy stored] (read: LiveRead) in
            read.place.mustContain(stored) && read.mayReach(stored)
        }
        let holders = parts.values.filter(isHolder)

        // Every holder leaves before any narrowed read joins the read live at its place, since a holder still live
        // there would cover the elements the narrowed read skips.
        parts = parts.filter { !isHolder($0.value) }

        for holder in holders {
            // The holder keeps what it reads beside the path, and so does each level below it, read whole until now.
            keepParts(of: holder, besides: stored.steps[holder.place.steps.count], in: places)
            for depth in (holder.place.steps.count + 1)..<stored.steps.count {
                keepParts(of: LiveRead(place: stored.prefix(depth)), besides: stored.steps[depth], in: places)
            }
        }
    }

    /// Keeps live what `read` reads of its place once a store replaces the part that `step` leads into.
    private mutating func keepParts(
        of read: borrowing LiveRead,
        besides step: consuming PlaceStep,
        in places: borrowing PlaceTypes
    ) {
        switch places.type(of: read.place) {
        // An array stays one read that skips the replaced element, so the cost doesn't grow with its count. Once it
        // skips every element, it reads nothing.
        case .array(let count, _):
            guard case .element(let index) = step else {
                preconditionFailure("only a store at an index the IR writes narrows a read")
            }
            let narrowed = read.skipping(index)
            if narrowed.skippedElements.count < count {
                add(narrowed)
            }

        case .named(.structure(let id)):
            switch places.types[id] {
            // A payload store preserves the active case and its other values. Inactive cases share these bytes.
            case .enumeration(let enumeration):
                guard case .payload(let variant, let position) = step else {
                    preconditionFailure("a match can only write the active payload")
                }
                add(LiveRead(place: read.place.appending(.discriminant)))
                for index in enumeration.cases[variant.index].payload.indices where index != position {
                    add(LiveRead(place: read.place.appending(.payload(variant, index))))
                }

            // A struct's other fields stay live one by one.
            case .structure(let structure):
                for field in structure.fields.indices where PlaceStep.field(field) != step {
                    add(LiveRead(place: read.place.appending(.field(field))))
                }
            }

        // No step leads into any other value.
        case .scalar, .void, .pointer:
            preconditionFailure("a store replaces a part of a value that has none")
        }
    }
}

/// A later read of the value at `place`, and of every part inside it, but for the elements of the array it holds at
/// `skippedElements`, whose values stores replace before the read.
private struct LiveRead: Equatable {
    let place: Place
    private(set) var skippedElements: Set<UInt64> = []

    init(place: consuming Place) {
        self.place = place
    }

    /// Whether the read may reach the value that a store to `stored` leaves: whether `stored` may overlap the place,
    /// outside the skipped elements.
    func mayReach(_ stored: borrowing Place) -> Bool {
        guard place.mayOverlap(stored) else {
            return false
        }

        // A store into a skipped element, which the place must contain, is replaced again before the read.
        let depth = place.steps.count
        guard place.mustContain(stored), stored.steps.count > depth, case .element(let index) = stored.steps[depth]
        else {
            return true
        }
        return !skippedElements.contains(index)
    }

    /// The same read, skipping the element at `index` too.
    func skipping(_ index: consuming UInt64) -> LiveRead {
        var narrowed = self
        narrowed.skippedElements.insert(index)
        return narrowed
    }

    /// Widens the read to also cover `other`, a read of the same place. An element stays skipped only where both skip
    /// it, since a store must replace it before each of them to leave its value unread.
    mutating func cover(_ other: borrowing LiveRead) {
        skippedElements.formIntersection(other.skippedElements)
    }
}
