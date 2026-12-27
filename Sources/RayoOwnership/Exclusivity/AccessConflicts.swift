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

        /// Whether the use can't overlap an access of `kind`: one that may change the place, and, where the use changes
        /// it, one that reads it.
        func conflicts(with kind: borrowing AccessKind) -> Bool {
            switch copy kind {
            case .read:
                self != .read
            case .modify:
                true
            case .locate:
                false
            }
        }
    }

    let places: PlaceTypes
    let accesses: BodyAccesses
    /// The accesses that a use may conflict with, which are all but those that only find a place.
    private let conflictingAccesses: AccessSet
    /// The errors found so far.
    private(set) var errors: [Diagnostic] = []

    init(places: consuming PlaceTypes, accesses: consuming BodyAccesses) {
        // Leave out the accesses that only find a place.
        var conflicting = AccessSet(count: accesses.capacity)
        for id in (0..<accesses.capacity).map(AccessID.init(index:)) {
            if let access = accesses[id], access.kind != .locate {
                conflicting.insert(id)
            }
        }
        conflictingAccesses = conflicting

        // Keep what names the places and leads through references.
        self.places = places
        self.accesses = accesses
    }

    /// Finds the conflicts at each of `effects`, a block's in their order, where `liveAfter` holds the accesses live
    /// just after each, as `AccessExtents` gives them. So a call's operands meet the accesses it passes, and its
    /// store meets only those that outlive it.
    mutating func check(_ effects: borrowing some Sequence<Effect>, liveAfter: borrowing [Set<AccessID>]) {
        for (effect, live) in zip(effects, liveAfter) {
            check(effect, against: live)
        }
    }

    /// Finds the conflicts of `effect` with the accesses in `live`: a read conflicts with a live modify access, and a
    /// move or a store, which changes its place, with any live access.
    private mutating func check(_ effect: consuming Effect, against live: consuming Set<AccessID>) {
        switch effect {
        case .read(let place, let range):
            check(.read, of: place, at: range, against: live)
        case .move(let place, let range),
            .moveNext(let place, let range):
            check(.move, of: place, at: range, against: live)
        case .store(let destination):
            check(.change, of: destination.place, at: destination.range, against: live)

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
            check(reach, of: access.place, at: access.range, against: live.subtracting([id]))

        // Using or ending an access, making a value depend on one, starting or ending a local's life, and leaving the
        // function reach no place anew.
        case .use,
            .end,
            .depend,
            .declare,
            .retire,
            .exit,
            .keepInUse:
            break
        }
    }

    /// Reports each access in `live` that conflicts with a use that `reach`es `place`, which the source names at
    /// `range`, or, where the use comes to it through a branch, with a use of the place that each branch names.
    private mutating func check(
        _ reach: consuming Reach,
        of place: consuming Place,
        at range: consuming SourceLocation,
        against live: borrowing Set<AccessID>,
    ) {
        // Most points have no access live that a use may conflict with, and nothing to check.
        let conflicting = (copy live).filter { conflictingAccesses.contains($0) }.sorted()
        guard !conflicting.isEmpty else {
            return
        }
        accesses.forEachReached(by: place, at: range) { reached in
            check(copy reach, ofNamed: reached, against: conflicting)
        }
    }

    /// Reports each access in `live` that conflicts with a use that `reach`es `used`: each that overlaps its place,
    /// where it or the use may change its place. Accesses that the use conflicts with in the same way, such as the
    /// borrows of one place on two paths, are one error, with a note for each. The errors and their notes follow the
    /// order of `live`, so it is sorted by the accesses' numbers.
    ///
    /// Only accesses from the same root conflict. The access that a reference depends on guards the place it names
    /// against every other name for it, and the compiler doesn't track what a pointer leads to.
    private mutating func check(
        _ reach: consuming Reach,
        ofNamed used: consuming ReachedPlace,
        against live: borrowing [AccessID],
    ) {
        // What a pointer leads to isn't tracked, so it conflicts with nothing.
        let place = used.place
        if case .pointee = place.root {
            return
        }

        // Gather the errors, each with the borrows that cause it.
        var conflicts = ConflictErrors()
        for id in copy live {
            // Find the access that is live.
            guard let held = accesses[id] else {
                preconditionFailure("a\(id.index) is live, but nothing begins it")
            }

            // Skip an access that can't conflict with the use, whatever its place.
            guard reach.conflicts(with: held.kind) else {
                continue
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
