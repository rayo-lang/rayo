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

    /// The places whose values some code reads later, each but the elements that stores replace before every read,
    /// by the root they start from, so that a store or a declaration changes only the reads of its own root. Each place
    /// keeps one read, which stands for the reads on every path, so the state grows with the places a function names
    /// and not with its paths. A root is left out where its reads are its `defaultReads`.
    private var live: [PlaceRoot: [Place: LiveRead]] = [:]
    /// Whether some path from the point leaves the function, which ends every reference still in use.
    private var leavesFunction = false

    /// The state at the end of a function, after which no code reads any local.
    init() {}

    func merged(with other: borrowing LivenessState) -> LivenessState {
        var merged = self
        merged.leavesFunction = leavesFunction || other.leavesFunction

        // What one side reads of a local joins what the other does.
        for (root, reads) in other.live where !root.isReferent {
            for read in reads.values {
                merged.add(read)
            }
        }

        // Either side may leave out a place that a reference names and still read it.
        let referents = live.keys.filter(\.isReferent) + other.live.keys.filter(\.isReferent)
        for root in referents {
            merged.setReads(from: root, to: reads(from: root))
            for read in other.reads(from: root).values {
                merged.add(read)
            }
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
        return reads(from: place.root).values.contains { $0.mayReach(place) }
    }

    /// The locals holding a value, in whole or in part, that some code reads later.
    var readLocals: [LocalID] {
        live.keys.compactMap { root in
            guard case .local(let local) = root else {
                return nil
            }
            return local
        }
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
            add(LiveRead(place: Place(root: .local(local))))
            if function.places.body.locals[local.index].isReference {
                add(LiveRead(place: Place(root: .referent(of: local))))
            }

        // An access that only finds its place leaves the value there to the access that reaches it later.
        case .begin(_, let access) where access.kind == .locate:
            break

        // Any other access reaches the value its place holds, whether it reads it or changes it.
        case .begin(_, let access):
            read(access.place, at: access.range, in: function.accesses)
            if access.isAddressed {
                readThroughPointer(to: access.place, in: function.accesses)
            }

        case .store(let destination):
            assign(destination.place, in: function.places)

        // A declaration starts its local's life, so no code before it reads a value the local holds after it, or a
        // place through the name that a reference gives it after.
        case .declare(let local):
            live[.local(local)] = nil
            live[.referent(of: local)] = nil

        // A retirement ends its local's life, and leaves the place a reference named to code that reads it whole by
        // another name.
        case .retire(let local):
            live[.local(local)] = nil
            if function.places.body.locals[local.index].isReference {
                add(LiveRead(place: Place(root: .referent(of: local))))
            }

        case .exit:
            leavesFunction = true
            readReturnedParameters(of: function.places.body)

        // Reaching a place through an access reads it through the access's beginning, and a dependence leaves its
        // place's value as it is.
        case .use,
            .end,
            .depend:
            break
        }
    }

    /// Reads the value at each place that code reaches as `place`, which the source names at `range`.
    private mutating func read(
        _ place: consuming Place,
        at range: consuming SourceLocation,
        in accesses: borrowing BodyAccesses,
    ) {
        accesses.forEachReached(by: place, at: range) { reached in
            add(LiveRead(place: reached.place))
        }
    }

    /// Reads what a pointer to `place` may lead to, a step at a time with `advanced(by:)`: every part of its root, and
    /// of each local that may hold it.
    private mutating func readThroughPointer(to place: borrowing Place, in accesses: borrowing BodyAccesses) {
        add(LiveRead(place: Place(root: place.root)))
        for local in accesses.holders(of: place).locals {
            add(LiveRead(place: Place(root: .local(local))))
        }
    }

    /// Reads each parameter of `body` whose value its caller reads once the function returns.
    private mutating func readReturnedParameters(of body: borrowing IRBody) {
        for (index, local) in body.locals.enumerated() where local.parameterConvention?.isReadAtReturn == true {
            add(LiveRead(place: Place(root: .local(LocalID(index: index)))))
        }
    }

    /// Leaves what `stored` held before a store to it unread by any code after the store.
    private mutating func assign(_ stored: consuming Place, in places: borrowing PlaceTypes) {
        // A store at a pointer's address leaves every value the state tracks as it is.
        let root = stored.root
        if case .pointee = root {
            return
        }
        // A store to an element at an index a local holds doesn't say which element it replaces, and a loop may store
        // a new index in that local before the next read through it, so the store leaves every value live.
        guard stored.indexLocals.isEmpty else {
            return
        }

        // The store replaces the place's value, and the values of the parts inside it.
        removeReads(from: root) { stored.mustContain($0.place) }
        narrowHolders(of: stored, of: places)
    }

    /// Narrows each live read of a place that holds `stored` inside it to the parts beside the path down to `stored`,
    /// at each level, since a store to `stored` leaves only their values for that read.
    private mutating func narrowHolders(of stored: consuming Place, of places: borrowing PlaceTypes) {
        // A read that already skips the element `stored` lies in leaves it to a later store, and stays as it is.
        let isHolder = { (read: LiveRead) in read.place.mustContain(stored) && read.mayReach(stored) }
        let root = stored.root
        let holders = reads(from: root).values.filter(isHolder)

        // Every holder leaves before any narrowed read joins the read live at its place, since a holder still live
        // there would cover the elements the narrowed read skips.
        removeReads(from: root, where: isHolder)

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

    /// Adds `incoming`, unless it lies at a pointer's address, to the reads from its root.
    private mutating func add(_ incoming: consuming LiveRead) {
        let read = consume incoming
        let root = read.place.root
        if case .pointee = root {
            return
        }

        // A place whose whole counts as read has no part left to add.
        if live[root] == nil, readsWholeByDefault(root) {
            return
        }

        // A read of the same place already there comes to cover both, and skips only the elements that both skip.
        live[root, default: [:]][read.place, default: read].cover(read)

        // A read of the whole of what a reference names covers the reads of its parts.
        let whole = Place(root: root)
        if root.isReferent, let covering = live[root]?[whole], covering == LiveRead(place: whole) {
            setReads(from: root, to: [whole: covering])
        }
    }

    /// Removes the reads from `root` that `isRemoved` picks.
    private mutating func removeReads(
        from root: consuming PlaceRoot,
        where isRemoved: borrowing (LiveRead) -> Bool
    ) {
        let kept = reads(from: copy root).filter { !isRemoved($0.value) }
        setReads(from: root, to: kept)
    }

    /// The later reads from `root`, by the place each reads.
    private func reads(from root: consuming PlaceRoot) -> [Place: LiveRead] {
        live[root] ?? defaultReads(from: root)
    }

    /// Keeps `reads` as the later reads from `root`, and leaves the root out where they are its default ones.
    private mutating func setReads(from root: borrowing PlaceRoot, to reads: consuming [Place: LiveRead]) {
        live[root] = reads == defaultReads(from: root) ? nil : reads
    }

    /// Whether a root that the state leaves out is read whole, as the place a reference names is once the function
    /// ends.
    private func readsWholeByDefault(_ root: consuming PlaceRoot) -> Bool {
        leavesFunction && root.isReferent
    }

    /// The later reads from a root that the state leaves out: of all of it, or none.
    private func defaultReads(from root: borrowing PlaceRoot) -> [Place: LiveRead] {
        guard readsWholeByDefault(copy root) else {
            return [:]
        }
        let whole = Place(root: root)
        return [whole: LiveRead(place: whole)]
    }
}

private extension PlaceRoot {
    /// Whether the root is the place that a reference names.
    var isReferent: Bool {
        if case .referent = self {
            true
        } else {
            false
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
