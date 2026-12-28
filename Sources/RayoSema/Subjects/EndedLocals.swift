import RayoCheckedModule

/// The locals whose places end with the `unsafe` blocks that a value ends in, so nothing can lend them to the
/// statement: each local that owns its value, and each reference to a place in one.
struct EndedLocals {
    private let names: NameScopes
    private var locals: Set<LocalID> = []
    /// Whether the temporaries that the value is made from ended too. A block that runs no statements ends none.
    private(set) var includesTemporaries = false

    /// None yet, where no block has ended. `names` gives what each local is.
    init(names: consuming NameScopes) {
        self.names = names
    }

    /// These locals, and those of a block that runs `statements`, once that block ends too.
    func endingBlock(after statements: borrowing [CheckedStmt]) -> EndedLocals {
        var ended = self
        ended.includesTemporaries = includesTemporaries || !statements.isEmpty
        for case .binding(let local, _, let value) in copy statements {
            ended.endLocal(local, givenBy: value)
        }
        return ended
    }

    /// Whether `place` ends with the blocks.
    func contains(_ place: borrowing CheckedPlace) -> Bool {
        switch place.root {
        case .local(let local, _):
            locals.contains(local)
        case .temporary(let value):
            containsPlace(lentBy: value)
        // Nothing the compiler tracks holds a pointer's place, so no block ends it.
        case .pointee:
            false
        }
    }

    /// The places that `value` names and that outlive the blocks, one for each of its branches that names such a place.
    /// The value lends the place or, where its type is implicitly copyable, copies it.
    func placesLeft(by value: borrowing CheckedExpr) -> [CheckedPlace] {
        switch value.kind {
        case .place(let place, _):
            leaves(place) ? [place] : []
        case .block(let statements, let value):
            placesLeft(by: CheckedBranch(statements: statements, value: value))
        case .if(_, let then, let otherwise):
            placesLeft(by: then) + placesLeft(by: otherwise)
        case .match(let match):
            endingBranches(of: match).flatMap { $0.locals.placesLeft(by: $0.body) }
        default:
            []
        }
    }

    /// The places that `branch` ends in and that outlive the blocks. A branch that gives no value names none.
    private func placesLeft(by branch: borrowing CheckedBranch) -> [CheckedPlace] {
        guard let value = branch.value else {
            return []
        }
        return endingBlock(after: branch.statements).placesLeft(by: value)
    }

    /// Whether `place` outlives the blocks, on some path at least.
    private func leaves(_ place: borrowing CheckedPlace) -> Bool {
        if case .temporary(let value) = place.root {
            !placesLeft(by: value).isEmpty
        } else {
            !contains(place)
        }
    }

    /// Adds `local`, which `value` gives its value or the place it refers to, unless that place outlives the blocks.
    private mutating func endLocal(_ local: consuming LocalID, givenBy value: borrowing CheckedExpr?) {
        if names[local].kind.refersToPlace, let value = copy value, !containsPlace(lentBy: value) {
            return
        }
        locals.insert(local)
    }

    /// Whether the place that `value` lends ends with the blocks, or may, where only one of its branches lends such a
    /// place. A value of its own lies in a temporary, which ends with them.
    private func containsPlace(lentBy value: borrowing CheckedExpr) -> Bool {
        switch value.kind {
        case .place(let place, .borrow),
            .place(let place, .lend),
            .place(let place, .lendForChange):
            contains(place)
        case .block(let statements, let value):
            containsPlace(lentBy: CheckedBranch(statements: statements, value: value))
        case .if(_, let then, let otherwise):
            containsPlace(lentBy: then) || containsPlace(lentBy: otherwise)
        case .match(let match):
            containsPlace(lentBy: match)
        default:
            true
        }
    }

    /// Whether the place that `branch` ends in ends with the blocks. A branch that gives no value lends none.
    private func containsPlace(lentBy branch: borrowing CheckedBranch) -> Bool {
        guard let value = branch.value else {
            return false
        }
        return endingBlock(after: branch.statements).containsPlace(lentBy: value)
    }

    /// Whether the place that some arm of `match` ends in ends with the blocks.
    private func containsPlace(lentBy match: borrowing CheckedMatch) -> Bool {
        endingBranches(of: match).contains { $0.locals.containsPlace(lentBy: $0.body) }
    }

    /// The body of each arm of `match`, with these locals and those that end with the match, which its body names.
    private func endingBranches(of match: borrowing CheckedMatch) -> [(locals: EndedLocals, body: CheckedBranch)] {
        // The arms' names refer to parts of the subject.
        var ended = self
        ended.endLocal(match.subject, givenBy: match.value)

        // Each arm's body sees the names that its patterns give.
        return match.arms.map { [ended] arm in
            (ended.endingBlock(after: arm.test.alternatives.flatMap(\.entry)), arm.body)
        }
    }
}
