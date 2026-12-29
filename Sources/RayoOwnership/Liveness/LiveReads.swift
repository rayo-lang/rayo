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
    private(set) var readReferences: NotedIDSet<LocalID>
    /// Whether each local is a reference, indexed by `LocalID`.
    private let isReference: [Bool]
    /// Whether some path from the point leaves the function, which ends every reference still in use. The place that a
    /// reference names is read whole from there on.
    private var leavesFunction = false

    /// No reads, in `body`.
    init(in body: borrowing IRBody) {
        locals = PersistentArray(Array(repeating: .none, count: body.locals.count))
        referents = PersistentArray(Array(repeating: nil, count: body.locals.count))
        readReferences = NotedIDSet(count: body.locals.count)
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

    /// Notes which references come to be read, and which no longer are, from here on.
    mutating func noteChanges() {
        readReferences.noteChanges()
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

/// The later reads of the places from one root: those whose values some code reads.
enum RootReads: Equatable {
    /// No reads.
    case none
    /// A read of all of the root, which covers the reads of its parts. Most locals are read so, and a function's state
    /// copies and compares the reads of many, so these take no storage of their own.
    case whole
    /// The reads of some parts of the root.
    indirect case parts(PartReads)

    /// Whether some read is of all of the root.
    var isWhole: Bool { self == .whole }
    /// Whether there are no reads.
    var isEmpty: Bool { self == .none }

    /// The reads of the root's parts, whatever they are.
    private var partReads: PartReads {
        switch self {
        case .none:
            PartReads()
        case .whole:
            PartReads(certain: .whole)
        case .parts(let reads):
            reads
        }
    }

    /// The reads that `reads`, those of a root's parts, come to.
    private init(_ reads: consuming PartReads) {
        self = if reads.certain.isWhole {
            .whole
        } else {
            reads.isEmpty ? .none : .parts(reads)
        }
    }

    /// The reads that these or `other` hold.
    func merged(with other: borrowing RootReads) -> RootReads {
        // A read of all of the root covers the others.
        switch (self, copy other) {
        case (.whole, _),
            (_, .whole):
            return .whole
        case (.none, let reads),
            (let reads, .none):
            return reads
        case (.parts(let reads), .parts(let otherReads)):
            return RootReads(reads.merged(with: otherReads))
        }
    }

    /// Whether some read already covers the value at `place`, a place from the root.
    func cover(_ place: borrowing Place) -> Bool {
        isWhole || partReads.cover(place)
    }

    /// Whether some read may reach the value that a store to `place`, a place from the root, leaves there.
    func reach(_ place: borrowing Place) -> Bool {
        isWhole || !isEmpty && partReads.reach(place)
    }

    /// Adds a read of the value at `place`, a place from the root, every part of it included.
    mutating func addRead(of place: borrowing Place) {
        if !isWhole {
            change { [place = copy place] in $0.addRead(of: place) }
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
        change { [stored = copy stored, places = copy places] in $0.assign(stored, in: places) }
    }

    /// Lends `change` the reads of the root's parts, which nothing else holds meanwhile, so that it changes them where
    /// they lie.
    private mutating func change(_ change: borrowing (inout PartReads) -> Void) {
        var reads = partReads
        self = .none
        change(&reads)
        self = RootReads(reads)
    }
}

/// The later reads of the parts of one root.
struct PartReads: Equatable {
    /// The reads of places that only fields and indices the IR writes lead to.
    fileprivate(set) var certain = PlaceReads.none
    /// The reads of places inside an element at an index that a local holds. A store to one element of the array
    /// leaves them live, since the read may be of another.
    private var throughIndexLocals = PlaceReads.none

    init(certain: consuming PlaceReads = .none) {
        self.certain = certain
    }

    /// Whether there are no reads.
    var isEmpty: Bool { certain.isEmpty && throughIndexLocals.isEmpty }

    /// The reads that these or `other` hold.
    func merged(with other: borrowing PartReads) -> PartReads {
        var merged = self
        merged.certain = certain.merged(with: other.certain)
        merged.throughIndexLocals = throughIndexLocals.merged(with: other.throughIndexLocals)
        return merged
    }

    /// Whether some read already covers the value at `place`.
    func cover(_ place: borrowing Place) -> Bool {
        place.indexLocals.isEmpty ? certain.cover(place) : throughIndexLocals.cover(place)
    }

    /// Whether some read may reach the value that a store to `place` leaves there.
    func reach(_ place: borrowing Place) -> Bool {
        certain.reach(place) || throughIndexLocals.reach(place)
    }

    /// Adds a read of the value at `place`, every part of it included.
    mutating func addRead(of place: borrowing Place) {
        if place.indexLocals.isEmpty {
            certain.addRead(of: place)
        } else {
            throughIndexLocals.addRead(of: place)
        }
    }

    /// Leaves what `stored` held before a store to it unread by any code after the store.
    mutating func assign(_ stored: borrowing Place, in places: borrowing PlaceTypes) {
        certain.assign(stored, in: places)
        throughIndexLocals.assign(stored, in: places)
    }
}
