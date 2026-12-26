import RayoDiagnostics
import RayoIR
import RayoSource

/// The conflicts in one function under the law of exclusivity: two accesses live at once over overlapping places,
/// where either changes its place. A move out of a place, and a store to it, change it at that point, and a read,
/// whether of an operand or of a local that holds an index, reads it there.
struct AccessConflicts {
    /// What a use does with the place it reaches, which decides the live accesses it conflicts with, and the error.
    private enum Reach {
        case read
        case change
        case move

        /// The access the use makes of its place: a read reads it, and a change or a move changes it.
        var kind: AccessKind {
            self == .read ? .read : .modify
        }
    }

    let places: PlaceTypes
    let accesses: BodyAccesses
    /// The errors found so far.
    private(set) var errors: [Diagnostic] = []

    init(places: consuming PlaceTypes, accesses: consuming BodyAccesses) {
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
            let reach: Reach = access.kind == .read ? .read : .change
            check(reach, of: access.place, at: access.range, against: live.subtracting([id]))

        // Using or ending an access, making a value depend on one, starting or ending a local's life, and leaving the
        // function reach no place anew.
        case .use,
            .end,
            .depend,
            .declare,
            .retire,
            .exit,
            .otherTargetRead:
            break
        }
    }

    /// Reports each access in `live` that conflicts with a use that `reach`es `place`, which the source names at
    /// `range`: each that overlaps `place`, where it or the use may change its place. Accesses that the use conflicts
    /// with in the same way, such as the borrows of one place on two paths, are one error, with a note for each.
    ///
    /// Only accesses from the same root conflict. The access that a reference depends on guards the place it names
    /// against every other name for it, and the compiler doesn't track what a pointer leads to.
    private mutating func check(
        _ reach: consuming Reach,
        of place: consuming Place,
        at range: consuming SourceLocation,
        against live: borrowing Set<AccessID>,
    ) {
        // What a pointer leads to isn't tracked, so it conflicts with nothing.
        if case .pointee = place.root {
            return
        }

        // Gather the errors, each with the borrows that cause it.
        var conflicts: [(code: ErrorCode, borrows: [Diagnostic.Note])] = []
        for id in live.sorted() {
            // Find the access that is live.
            guard let held = accesses[id] else {
                preconditionFailure("a\(id.index) is live, but nothing begins it")
            }

            // Skip an access that can't conflict with the use.
            guard held.place.root == place.root, held.place.mayOverlap(place),
                  reach.kind == .modify || held.kind == .modify
            else {
                continue
            }

            // A live modify access forbids any other access, and a live read access forbids a change or a move.
            let (name, borrowed) = (name(of: place), name(of: held.place))
            let code: ErrorCode = switch (held.kind, reach) {
            case (.modify, _):
                .usedWhileMutablyBorrowed(name: name, borrowed: borrowed)
            case (.read, .move):
                .movedWhileBorrowed(name: name, borrowed: borrowed)
            case (.read, _):
                .changedWhileBorrowed(name: name, borrowed: borrowed)
            }

            // Accesses that the use conflicts with in the same way share an error.
            let borrow = Diagnostic.Note(held.kind == .modify ? .mutableBorrow : .borrow, at: held.range)
            if let same = conflicts.firstIndex(where: { $0.code == code }) {
                conflicts[same].borrows.append(borrow)
            } else {
                conflicts.append((code, [borrow]))
            }
        }

        // Report each error once, with all its borrows.
        for conflict in conflicts {
            errors.append(Diagnostic(conflict.code, at: range, notes: conflict.borrows))
        }
    }

    /// The name of `place` as the source writes it.
    private func name(of place: borrowing Place) -> String {
        guard let name = places.sourceName(of: place) else {
            preconditionFailure("lowering accesses each temporary once, so no access to one conflicts")
        }
        return name
    }
}
