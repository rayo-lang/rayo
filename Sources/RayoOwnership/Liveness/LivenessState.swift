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
    private var reads: LiveReads
    /// The reads made through each reference that lowering added, by the access that finds the place they read, for
    /// each reference that later code reads through. Each read is made only on the paths on which that access gives the
    /// reference its place. Code reads through few at once, so a store looks at few, however many the function has.
    private var readsThroughBranches = PersistentMap<LocalID, [AccessID: BranchReads]>()

    /// The state at the end of `body`, after which no code reads any local.
    init(endOf body: borrowing IRBody) {
        reads = LiveReads(in: body)
    }

    func merged(with other: borrowing LivenessState) -> LivenessState {
        var merged = self
        merged.reads = reads.merged(with: other.reads)
        merged.readsThroughBranches = readsThroughBranches.merged(with: other.readsThroughBranches) { first, second in
            first.merging(second) { $0.merged(with: $1) }
        }
        return merged
    }

    /// Whether some code reads the value that a store to `place` just before this state leaves there: a later read
    /// of the place, of a part that may lie inside it, or of a value that may hold it. The compiler doesn't track what
    /// reads the memory at a pointer's address, so any code may read what a store there leaves. `accesses` are those of
    /// the body that the state comes from.
    func reads(_ place: borrowing Place, in accesses: borrowing BodyAccesses) -> Bool {
        // What a pointer leads to counts as read.
        if case .pointee = place.root {
            return true
        }

        // Any other place is read on every path, or through a reference that may lead to it.
        let references = accesses.references(leadingTo: place.root.holder)
        return reads.reach(place) || readsThroughBranches.entries(among: references).contains { _, branches in
            branches.values.contains { $0.reach(place) }
        }
    }

    /// The references whose own values some code reads later, whatever path led to it.
    var readReferences: NotedIDSet<LocalID> { reads.readReferences }

    var direction: DataflowDirection { .backward }

    /// Notes which references come to be read, and which no longer are, from here on.
    mutating func noteChanges() {
        reads.noteChanges()
    }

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

        // A run that leaves on another target hands its values to later code, but for those it replaces first.
        case .leaveOnOtherTarget(let path):
            var later = BranchReads()
            for place in path.handedOn {
                later.addRead(of: place)
            }
            for place in path.overwritten.reversed() {
                later.assign(place, in: function.places)
            }
            reads.add(later)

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
            assign(destination.place, in: function)

        // A declaration starts its local's life, so no code before it reads a value the local holds after it, or a
        // place through the name that a reference gives it after.
        case .declare(let local):
            forget(.local(local), in: function.accesses)
            forget(.referent(of: local), in: function.accesses)
            readsThroughBranches[local] = nil

        // A retirement ends its local's life, and leaves the place a reference named to code that reads it whole by
        // another name.
        case .retire(let local):
            forget(.local(local), in: function.accesses)
            if function.places.body.locals[local.index].isReference {
                reads.addRead(of: Place(root: .referent(of: local)))
            }

        case .exit:
            reads.leaveFunction()
            readReturnedParameters(of: function.places.body)

        // A branch gives the reference its place here, so of the reads through the reference, this path makes only
        // those of that place.
        case .depend(let reference, let id):
            if let reference = reference.local, let access = function.accesses[id], access.kind == .locate {
                keepReads(through: reference, of: access, id: id, in: function.accesses)
            }

        // Reaching a place through an access reads it through the access's beginning, and destroying a value is no use
        // of it.
        case .use,
            .end,
            .destroy,
            .displace:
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
        // A place that no access finds is read on every path.
        guard let id else {
            reads.addRead(of: place)
            return
        }

        // A read that later code makes already leaves the state sharing all it shares.
        let reference = root.holder
        guard readsThroughBranches[reference]?[id]?.cover(place) != true else {
            return
        }
        readsThroughBranches.change(at: reference, startingFrom: [:]) { [place] in
            $0[id, default: BranchReads()].addRead(of: place)
        }
    }

    /// Keeps, of the reads through `reference`, those of the place that `access`, whose ID is `id`, finds for it, since
    /// only that access gives it a place on the paths that come here.
    private mutating func keepReads(
        through reference: consuming LocalID,
        of access: borrowing Access,
        id: consuming AccessID,
        in accesses: borrowing BodyAccesses,
    ) {
        guard let branches = readsThroughBranches[reference] else {
            return
        }
        readsThroughBranches[reference] = nil

        // A place found through another such reference is the one that some branch gave that reference.
        var others: Set<AccessID> = []
        accesses.forEachReached(by: access.place, at: access.range) { reached in
            if let other = reached.foundBy {
                others.insert(other)
            }
        }
        guard others.isEmpty else {
            readsThroughBranches.change(at: access.place.root.holder, startingFrom: [:]) {
                $0.merge(branches.filter { others.contains($0.key) }) { $0.merged(with: $1) }
            }
            return
        }

        // Code before here that leads to any other makes its reads on every path.
        if let own = branches[id] {
            reads.add(own)
        }
    }

    /// Reads each parameter of `body` whose value its caller reads once the function returns.
    private mutating func readReturnedParameters(of body: borrowing IRBody) {
        for (index, local) in body.locals.enumerated() where local.parameterConvention?.isReadAtReturn == true {
            reads.addRead(of: Place(root: .local(LocalID(index: index))))
        }
    }

    /// Leaves what `stored` held before a store to it unread by any code after the store.
    private mutating func assign(_ stored: borrowing Place, in function: borrowing Function) {
        reads.assign(copy stored, in: function.places)
        changeReadsThroughBranches(leadingTo: stored.root, in: function.accesses) { reads in
            reads.assign(copy stored, in: function.places)
        }
    }

    /// Forgets the reads from `root`, which starts another life after them.
    private mutating func forget(_ root: consuming PlaceRoot, in accesses: borrowing BodyAccesses) {
        reads.forget(copy root)
        changeReadsThroughBranches(leadingTo: copy root, in: accesses) { [root] in $0.forget(root) }
    }

    /// Makes `change` to the reads through each reference that may lead to a place from `root`. No read through any
    /// other is of such a place.
    private mutating func changeReadsThroughBranches(
        leadingTo root: borrowing PlaceRoot,
        in accesses: borrowing BodyAccesses,
        _ change: borrowing (inout BranchReads) -> Void,
    ) {
        let references = accesses.references(leadingTo: root.holder)
        for (reference, var branches) in readsThroughBranches.entries(among: references) {
            // Change the reads of each branch's place, and write them back at once.
            for id in branches.keys {
                change(&branches[id]!)
            }
            readsThroughBranches[reference] = branches
        }
    }
}
