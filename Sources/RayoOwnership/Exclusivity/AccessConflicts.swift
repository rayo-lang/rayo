import RayoDiagnostics
import RayoIR
import RayoSource

/// The conflicts in one function under the law of exclusivity: two accesses live at once over overlapping places,
/// where either changes its place. A move out of a place, and a store to it, change it at that point, and a read,
/// whether of an operand or of a local that holds an index, reads it there. An access that only finds a place overlaps
/// any other.
struct AccessConflicts {
    /// What a use does with the place it reaches, which decides the live accesses it conflicts with, and the error.
    private enum Reach {
        case read
        case change
        case move
    }

    let places: PlaceTypes
    let accesses: BodyAccesses
    /// The accesses live at the point that the check has come to.
    private var live: LiveAccessesByRoot
    /// The errors found so far in the block being checked.
    private var errors: [Diagnostic] = []

    init(places: consuming PlaceTypes, accesses: consuming BodyAccesses) {
        live = LiveAccessesByRoot(localCount: places.body.locals.count, accesses: accesses)
        self.places = places
        self.accesses = accesses
    }

    /// The conflicts at each of `effects`, a block's in their order, where `blockLive` says which accesses are live
    /// between them. Each effect meets those live just after it. So a call's operands meet the accesses it passes, and
    /// its store meets only those that outlive it.
    mutating func errors(
        at effects: borrowing ArraySlice<Effect>,
        live blockLive: borrowing AccessExtents.BlockLiveness,
    ) -> [Diagnostic] {
        // Come to the start of the block, with none of its errors found.
        live.move(to: blockLive.atEntry)
        errors.removeAll()

        // Take in what each effect changes before checking it.
        var changes = blockLive.changes[...]
        for (index, effect) in (copy effects).enumerated() {
            while let change = changes.first, change.effect == index {
                live.toggle(change.access)
                changes.removeFirst()
            }
            check(effect)
        }
        return errors
    }

    /// Finds the conflicts of `effect` with the live accesses: a read conflicts with a live modify access, and a move
    /// or a store, which changes its place, with any live access.
    private mutating func check(_ effect: consuming Effect) {
        switch effect {
        case .read(let place, let range):
            check(.read, of: place, at: range)
        case .move(let place, let range),
            .moveNext(let place, let range):
            check(.move, of: place, at: range)
        case .store(let destination):
            check(.change, of: destination.place, at: destination.range)

        // An access conflicts with each other access that is live once it has begun.
        case .begin(let id, let access):
            let reach: Reach
            switch access.kind {
            case .read:
                reach = .read
            case .modify:
                reach = .change
            // One that only finds its place reaches nothing there.
            case .locate:
                return
            }
            check(reach, of: access.place, at: access.range, begunAs: id)

        // Using or ending an access, making a value depend on one, starting or ending a local's life, and leaving the
        // function reach no place anew.
        case .use,
            .end,
            .depend,
            .declare,
            .retire,
            .exit,
            .keepInUse,
            .leaveOnOtherTarget,
            .destroy,
            .displace:
            break
        }
    }

    /// Reports each live access that conflicts with a use that `reach`es `place`, which the source names at `range`,
    /// or, where the use comes to it through a branch, with a use of the place that each branch names. Where the use
    /// is an access itself, `own` is its ID, and it doesn't conflict with itself.
    private mutating func check(
        _ reach: consuming Reach,
        of place: consuming Place,
        at range: consuming SourceLocation,
        begunAs own: consuming AccessID? = nil,
    ) {
        accesses.forEachReached(by: place, at: range) { reached in
            check(copy reach, ofNamed: reached, begunAs: own)
        }
    }

    /// Reports each live access but `own` that conflicts with a use that `reach`es `used`: each that overlaps its
    /// place, where it or the use may change its place. Accesses that the use conflicts with in the same way, such as
    /// the borrows of one place on two paths, are one error, with a note for each. The errors and their notes follow
    /// the order of the accesses' numbers.
    ///
    /// Only accesses from the same root conflict. The access that a reference depends on guards the place it names
    /// against every other name for it, and the compiler doesn't track what a pointer leads to.
    private mutating func check(
        _ reach: consuming Reach,
        ofNamed used: consuming ReachedPlace,
        begunAs own: borrowing AccessID?,
    ) {
        // A read only conflicts with an access that may change its place.
        let place = used.place
        let others = reach == .read ? live.modifying(from: place.root) : live.all(from: place.root)

        // Gather the errors, each with the borrows that cause it.
        var conflicts = ConflictErrors()
        for id in others where id != copy own {
            // Find the access that is live.
            guard let held = accesses[id] else {
                preconditionFailure("a\(id.index) is live, but nothing begins it")
            }

            // Note each place it holds that overlaps the use's.
            accesses.forEachReached(by: held.place, at: held.range) { borrowed in
                guard borrowed.place.root == place.root, borrowed.place.mayOverlap(place) else {
                    return
                }
                let code = error(for: reach, of: place, against: held.kind, holding: borrowed.place)
                let note = Diagnostic.Note(held.kind == .modify ? .mutableBorrow : .borrow, at: borrowed.range)
                conflicts.add(note, to: code)
            }
        }

        // Report each error once, with all its borrows.
        for conflict in conflicts.list {
            errors.append(Diagnostic(conflict.code, at: used.range, notes: conflict.borrows))
        }
    }

    /// The error for a use that `reach`es `place` while an access of `kind` holds `borrowed`, which overlaps it. A
    /// modify access forbids any use, and any other forbids a change or a move.
    private func error(
        for reach: borrowing Reach,
        of place: borrowing Place,
        against kind: borrowing AccessKind,
        holding borrowed: borrowing Place,
    ) -> ErrorCode {
        let (name, borrowed) = (name(of: place), name(of: borrowed))
        return switch (copy kind, copy reach) {
        case (.modify, _):
            .usedWhileMutablyBorrowed(name: name, borrowed: borrowed)
        case (_, .move):
            .movedWhileBorrowed(name: name, borrowed: borrowed)
        case (_, _):
            .changedWhileBorrowed(name: name, borrowed: borrowed)
        }
    }

    /// The name of `place` as the source writes it.
    private func name(of place: borrowing Place) -> String {
        guard let name = places.sourceName(of: place) else {
            preconditionFailure("no access to a local that the source doesn't name conflicts with another")
        }
        return name
    }
}

/// The errors for the conflicts of one use, in the order they are found, each with the borrows that cause it. Accesses
/// that the use conflicts with in the same way share an error, and a place that two of them hold is noted once.
private struct ConflictErrors {
    private(set) var list: [(code: ErrorCode, borrows: [Diagnostic.Note])] = []

    mutating func add(_ borrow: consuming Diagnostic.Note, to code: consuming ErrorCode) {
        // Start an error for a conflict of another kind.
        guard let same = list.firstIndex(where: { [code = copy code] in $0.code == code }) else {
            list.append((code, [borrow]))
            return
        }

        // Add a place that isn't noted yet to the one there is.
        if !list[same].borrows.contains(copy borrow) {
            list[same].borrows.append(borrow)
        }
    }
}
