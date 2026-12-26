import RayoCheckedModule
import RayoIR
import RayoSource

/// Which locals, which places that references name, and which parts inside either, hold a value that some code reads
/// later, at a point.
///
/// A place that a reference names lives on once the reference retires, and other code may read it by another name. So
/// what the state says of such a place holds only in a body whose retirements are written in.
struct LivenessState: DataflowState {
    /// What the state needs to know of a function: its places' types, and where each place may lie.
    struct Function {
        let places: PlaceTypes
        let accesses: BodyAccesses
    }

    /// The reads that some code after the point makes, whatever path led to it.
    private var reads = LiveReads()
    /// The reads made through each reference that lowering added, by the reference and the access that finds the place
    /// they read. Each is made only on the paths on which that access gives the reference its place.
    private var readsThroughBranches: [LocalID: [AccessID: LiveReads]] = [:]

    /// The state at the end of a function, after which no code reads any local.
    init() {}

    func merged(with other: borrowing LivenessState) -> LivenessState {
        var merged = self
        merged.reads = reads.merged(with: other.reads)
        for (reference, reads) in other.readsThroughBranches {
            merged.addReads(reads, through: reference)
        }
        return merged
    }

    /// Whether some code reads the value that a store to `place` just before this state leaves there: a later read
    /// of the place, of a part that may lie inside it, or of a value that may hold it. The compiler doesn't track what
    /// reads the memory at a pointer's address, so any code may read what a store there leaves.
    func reads(_ place: borrowing Place) -> Bool {
        if case .pointee = place.root {
            return true
        }
        return reads.reach(place) || readsThroughBranches.values.contains { branches in
            branches.values.contains { $0.reach(place) }
        }
    }

    /// The locals holding a value, in whole or in part, that some code reads later.
    var readLocals: [LocalID] {
        reads.locals + readsThroughBranches.values.flatMap { $0.values.flatMap(\.locals) }
    }

    var direction: DataflowDirection { .backward }

    /// Takes the state across `effect`, an effect in `function`.
    mutating func apply(_ effect: consuming Effect, in function: borrowing Function) {
        switch effect {
        // A read and a move both read the value the place holds.
        case .read(let place, let range),
            .move(let place, let range),
            .moveNext(let place, let range):
            read(place, at: range, in: function.accesses)

        // Every part of a local kept in use counts as read, and so does every part of the place it names.
        case .keepInUse(let local):
            reads.addRead(of: Place(root: .local(local)))
            if function.places.body.locals[local.index].isReference {
                reads.addRead(of: Place(root: .referent(of: local)))
            }

        // An access that only finds its place leaves the value there to what reaches it later.
        case .begin(_, let access) where access.kind == .locate:
            break

        // Any other access reaches the value its place holds, whether it reads it or changes it.
        case .begin(_, let access):
            read(access.place, at: access.range, in: function.accesses)
            if access.isAddressed {
                readThroughPointer(to: access.place, at: access.range, in: function.accesses)
            }

        case .store(let destination):
            assign(destination.place, in: function.places)

        // A declaration starts its local's life, so no code before it reads a value the local holds after it, or a
        // place through the name that a reference gives it after.
        case .declare(let local):
            forget(.local(local))
            forget(.referent(of: local))
            readsThroughBranches[local] = nil

        // A retirement ends its local's life, and leaves the place a reference named to code that reads it whole by
        // another name.
        case .retire(let local):
            forget(.local(local))
            if function.places.body.locals[local.index].isReference {
                reads.addRead(of: Place(root: .referent(of: local)))
            }

        case .exit:
            reads.leavesFunction = true
            readReturnedParameters(of: function.places.body)

        // A branch gives the reference its place here, so of the reads through the reference, this path makes only
        // those of that place.
        case .depend(let reference, let id):
            if let reference = reference.local, let access = function.accesses[id], access.kind == .locate {
                keepReads(through: reference, of: access, id: id, in: function.accesses)
            }

        // Reaching a place through an access reads it through the access's beginning.
        case .use,
            .end:
            break
        }
    }

    /// Reads the value at each place that code reaches as `place`, which the source names at `range`.
    private mutating func read(
        _ place: consuming Place,
        at range: consuming SourceLocation,
        in accesses: borrowing BodyAccesses,
    ) {
        let root = place.root
        accesses.forEachReached(by: place, at: range) { reached in
            addRead(of: reached.place, through: root, foundBy: reached.foundBy)
        }
    }

    /// Reads what a pointer to `place`, which the source names at `range`, may lead to, a step at a time with
    /// `advanced(by:)`: every part of its root, and of each local that may hold it.
    private mutating func readThroughPointer(
        to place: borrowing Place,
        at range: borrowing SourceLocation,
        in accesses: borrowing BodyAccesses,
    ) {
        let root = place.root
        accesses.forEachReached(by: copy place, at: copy range) { reached in
            addRead(of: Place(root: reached.place.root), through: root, foundBy: reached.foundBy)
            for local in accesses.holders(of: reached.place).locals {
                addRead(of: Place(root: .local(local)), through: root, foundBy: reached.foundBy)
            }
        }
    }

    /// Adds a read of `place`, which code reaches from `root`: one that the access `id` finds for the reference at
    /// `root`, or, without one, a place that code reaches on every path.
    private mutating func addRead(
        of place: consuming Place,
        through root: borrowing PlaceRoot,
        foundBy id: consuming AccessID?,
    ) {
        guard let id else {
            reads.addRead(of: place)
            return
        }
        readsThroughBranches[root.holder, default: [:]][id, default: LiveReads()].addRead(of: place)
    }

    /// Adds `branches`, the reads through `reference` of the place that each access finds for it.
    private mutating func addReads(_ branches: borrowing [AccessID: LiveReads], through reference: consuming LocalID) {
        readsThroughBranches[reference, default: [:]].merge(copy branches) { $0.merged(with: $1) }
    }

    /// Keeps, of the reads through `reference`, those of the place that `access`, whose ID is `id`, finds for it, since
    /// only that access gives it a place on the paths that come here.
    private mutating func keepReads(
        through reference: consuming LocalID,
        of access: borrowing Access,
        id: consuming AccessID,
        in accesses: borrowing BodyAccesses,
    ) {
        guard let branches = readsThroughBranches.removeValue(forKey: reference) else {
            return
        }

        // A place found through another such reference is the one that some branch gave that reference.
        var others: Set<AccessID> = []
        accesses.forEachReached(by: access.place, at: access.range) { reached in
            if let other = reached.foundBy {
                others.insert(other)
            }
        }
        guard others.isEmpty else {
            addReads(branches.filter { others.contains($0.key) }, through: access.place.root.holder)
            return
        }

        // Code before here that leads to any other makes its reads on every path.
        if let own = branches[id] {
            reads = reads.merged(with: own)
        }
    }

    /// Reads each parameter of `body` whose value its caller reads once the function returns.
    private mutating func readReturnedParameters(of body: borrowing IRBody) {
        for (index, local) in body.locals.enumerated() where local.parameterConvention?.isReadAtReturn == true {
            reads.addRead(of: Place(root: .local(LocalID(index: index))))
        }
    }

    /// Leaves what `stored` held before a store to it unread by any code after the store.
    private mutating func assign(_ stored: consuming Place, in places: borrowing PlaceTypes) {
        reads.assign(copy stored, in: places)
        changeReadsThroughBranches { $0.assign(copy stored, in: places) }
    }

    /// Forgets the reads from `root`, which starts another life after them.
    private mutating func forget(_ root: consuming PlaceRoot) {
        reads.forget(copy root)
        changeReadsThroughBranches { $0.forget(copy root) }
    }

    /// Makes `change` to the reads through each reference that lowering added.
    private mutating func changeReadsThroughBranches(_ change: borrowing (inout LiveReads) -> Void) {
        for (reference, branches) in readsThroughBranches {
            for (id, var reads) in branches {
                change(&reads)
                readsThroughBranches[reference]?[id] = reads
            }
        }
    }
}
