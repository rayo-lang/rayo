import RayoCheckedModule

/// The locals whose places end with the `unsafe` blocks that a value ends in, so nothing can lend them to the
/// statement: each local that owns its value, and each reference to a place in one.
struct EndedLocals {
    private let names: NameScopes
    private var locals: Set<LocalID> = []

    /// None yet, where no block has ended. `names` gives what each local is.
    init(names: consuming NameScopes) {
        self.names = names
    }

    /// These locals, and those of a block that runs `statements`, once that block ends too.
    func endingBlock(after statements: borrowing [CheckedStmt]) -> EndedLocals {
        var ended = self
        for case .binding(let local, _, let value) in copy statements {
            ended.endLocal(local, givenBy: value)
        }
        return ended
    }

    /// Whether `place` ends with the blocks, or may, where only one of the branches that lend it ends it.
    func contains(_ place: borrowing CheckedPlace) -> Bool {
        end(of: place).endsOnSomePath
    }

    /// Whether `value` names a place that outlives the blocks, which it lends or, where the place's type is implicitly
    /// copyable, copies. It may, where only one of its branches names such a place.
    func leavesPlace(namedBy value: borrowing CheckedExpr) -> Bool {
        end(ofPlaceGivenBy: value).lastsOnSomePath
    }

    /// Adds `local`, which `value` gives its value or the place it refers to, unless that place outlives the blocks.
    private mutating func endLocal(_ local: consuming LocalID, givenBy value: borrowing CheckedExpr?) {
        if names[local].kind.refersToPlace, let value = copy value, !end(ofPlaceGivenBy: value).endsOnSomePath {
            return
        }
        locals.insert(local)
    }

    /// What becomes of `place` once the blocks end.
    private func end(of place: borrowing CheckedPlace) -> PlaceEnd {
        switch place.root {
        case .local(let local, _):
            locals.contains(local) ? .ends : .lasts
        case .temporary(let value):
            end(ofPlaceGivenBy: value)
        // Nothing the compiler tracks holds a pointer's place, so no block ends it.
        case .pointee:
            .lasts
        }
    }

    /// What becomes of the place that `value` gives once the blocks end: the one it lends, or the temporary that holds
    /// a value of its own, which ends with them.
    private func end(ofPlaceGivenBy value: borrowing CheckedExpr) -> PlaceEnd {
        switch value.kind {
        case .place(let place, .borrow),
            .place(let place, .lend),
            .place(let place, .lendForChange):
            end(of: place)

        // A copy ends with the blocks, though the place it was made of may last.
        case .place(let place, .copy),
            .place(let place, .move):
            end(of: place).joined(with: .ends)

        // A block or a branch gives what it ends in.
        case .block(let statements, let value):
            end(ofPlaceGivenBy: CheckedBranch(statements: statements, value: value))
        case .if(_, let then, let otherwise):
            end(ofPlaceGivenBy: then).joined(with: end(ofPlaceGivenBy: otherwise))
        case .match(let match):
            end(ofPlaceGivenBy: match)
        default:
            .ends
        }
    }

    /// What becomes of the place that `branch` ends in. A branch that gives no value gives no place.
    private func end(ofPlaceGivenBy branch: borrowing CheckedBranch) -> PlaceEnd {
        guard let value = branch.value else {
            return .none
        }
        return endingBlock(after: branch.statements).end(ofPlaceGivenBy: value)
    }

    /// What becomes of the places that the arms of `match` end in.
    private func end(ofPlaceGivenBy match: borrowing CheckedMatch) -> PlaceEnd {
        // The arms' names refer to parts of the subject.
        var ended = self
        ended.endLocal(match.subject, givenBy: match.value)

        // Each arm's body sees the names that its patterns give.
        return match.arms.reduce(.none) { end, arm in
            let names = arm.test.alternatives.flatMap(\.entry)
            return end.joined(with: ended.endingBlock(after: names).end(ofPlaceGivenBy: arm.body))
        }
    }
}

/// What becomes of the place that a value gives, which may be another on each path, once the blocks around it end.
private struct PlaceEnd {
    var endsOnSomePath: Bool
    var lastsOnSomePath: Bool

    static let ends = PlaceEnd(endsOnSomePath: true, lastsOnSomePath: false)
    static let lasts = PlaceEnd(endsOnSomePath: false, lastsOnSomePath: true)
    /// No path gives a place.
    static let none = PlaceEnd(endsOnSomePath: false, lastsOnSomePath: false)

    /// What becomes of the place where the value may give either's.
    func joined(with other: consuming PlaceEnd) -> PlaceEnd {
        PlaceEnd(
            endsOnSomePath: endsOnSomePath || other.endsOnSomePath,
            lastsOnSomePath: lastsOnSomePath || other.lastsOnSomePath,
        )
    }
}
