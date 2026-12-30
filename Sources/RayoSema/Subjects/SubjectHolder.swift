import RayoCheckedModule
import RayoSource

/// Holds the subject of a statement that names parts of it. How the source writes the subject says how it is held:
/// lent shared with `&`, lent for change with `mutable`, or owned as any other value is.
struct SubjectHolder {
    let expressions: ExpressionChecker
    /// The position that the statement's subject stands in, given the strongest borrow that it accepts.
    let position: @Sendable (Position.SubjectBorrow) -> Position
    private var names: NameScopes { expressions.names }

    /// What a subject gives the statement: a value to hold, or a place to refer to.
    private struct Given {
        let value: CheckedExpr
        /// What the hidden local is: a reference of the kind the source lends the place as, or the value's owner.
        let kind: LocalKind
        /// What the subject lends with `&`, or nil for any other.
        var shared: SharedSubject?
        /// What keeps the subject in the temporary it is a part of, or nil where it is no such part.
        var keeper: SubjectKeeper?
    }

    /// Holds what `value`, a subject checked on its own, gives: the value itself, or a reference to a place it lends.
    /// Returns nil after reporting a subject that can't be held.
    func subject(giving value: borrowing CheckedValue) -> HeldSubject? {
        // Find what the subject gives.
        guard let given = given(by: value, after: EndedLocals(names: names)) else {
            return nil
        }

        // Hold it, and say what the names refer to parts of.
        var subject = held(given.value, kind: given.kind)
        subject?.shared = given.shared
        subject?.keeper = given.keeper
        return subject
    }

    /// Declares a hidden local of `kind` for `value`: one that holds the value, or a reference to the place it names.
    /// The names of its parts own them where the local holds the value, and are references of its kind otherwise.
    func held(_ value: consuming CheckedExpr, kind: consuming LocalKind) -> HeldSubject? {
        // A reference leaves the parts where they lie, and a local that holds the value gives them up.
        let partUse: PartUse = switch copy kind {
        case .refLet:
            .borrow
        case .refVar:
            .lendForChange
        case .let,
            .var,
            .ownedPart,
            .parameter,
            .deinitSelf,
            .initSelf:
            .move
        }

        // Check that a value the local itself holds fits on the stack. A reference leaves its value in its place,
        // however large it is.
        let errors = expressions.errors
        if partUse == .move,
           !expressions.module.declarations.fitsOnStack(value.type, at: value.range, reporting: errors) {
            return nil
        }

        // Use the local in place of the value from here on.
        let local = names.addHidden(value.type, kind: kind, at: value.range)
        return HeldSubject(local: local, value: value, partUse: partUse)
    }

    /// Declares `name`, which the source writes at `range`, for a part of `subject` that holds a value of `type`.
    /// Returns nil after reporting a name that is taken.
    func declare(
        _ name: borrowing String,
        forPartOf subject: borrowing HeldSubject,
        holding type: consuming RayoType,
        at range: consuming SourceLocation,
    ) -> LocalID? {
        // The way the statement holds the subject says what the name is.
        guard let local = names.declare(copy name, type: type, kind: subject.partKind, at: range) else {
            return nil
        }

        // Keep what a `&` lends, or what keeps the subject whole, for the error on a change through the name or a move.
        if let shared = subject.shared {
            names.noteSubject(shared, lentTo: local)
        }
        if let keeper = subject.keeper {
            names.noteKeeper(keeper, ofPartIn: local)
        }
        return local
    }

    /// What `value`, a subject checked on its own, gives, or nil after reporting one that can't be held. `ended`
    /// tells which locals end with the `unsafe` blocks that end in it, before the statement uses the subject.
    private func given(by value: borrowing CheckedValue, after ended: borrowing EndedLocals) -> Given? {
        switch copy value {
        // A typed value is the statement's own.
        case .typed(let owned):
            Given(value: owned, kind: .let)

        // The form of any other says how the source gives it.
        case .waiting(let waiting):
            given(by: waiting, after: ended)
        }
    }

    /// What `waiting`, a subject that waits for its position, gives, or nil after reporting one that can't be held.
    private func given(by waiting: borrowing WaitingValue, after ended: borrowing EndedLocals) -> Given? {
        switch copy waiting {
        case .mutablyLentPlace(let mutable):
            return Given(value: mutable.placeExpression, kind: .refVar)
        case .lentPlace(let borrow):
            return given(borrowing: borrow, after: ended)
        case .barePlace(let bare):
            // A part that its temporary can't give up is named where it lies, and the temporary lives as long as the
            // names, unless it ended with a block.
            if !ended.includesTemporaries, let keeper = keeper(ofPart: bare) {
                let value = CheckedExpr(kind: .place(bare.place, .borrow), type: bare.placeType, range: bare.range)
                return Given(value: value, kind: .refLet, keeper: keeper)
            }
            let owned = expressions.given(bare, to: position(borrowAllowed(for: bare.place, after: ended)))
            return owned.map { Given(value: $0, kind: .let) }

        // An `unsafe` block gives what it ends in, after its statements.
        case .block(let block):
            return given(by: block.value, after: ended.endingBlock(after: block.statements)).map {
                Given(value: block.block(giving: $0.value), kind: $0.kind, shared: $0.shared, keeper: $0.keeper)
            }

        // The rest make a value of their own.
        case .numberLiteral,
            .operation,
            .arrayLiteral,
            .implicitMember,
            .missingResult,
            .typeValue,
            .branched:
            let settled = waiting.settled(toward: nil, at: position(.none), by: expressions)
            return settled.map { Given(value: $0, kind: .let) }
        }
    }

    /// What keeps `bare`, a part of a value that a temporary owns, from moving out of it, or nil where it may move,
    /// where it is copied implicitly, and for any other place, such as a local that a branch only lends.
    private func keeper(ofPart bare: borrowing BarePlace) -> SubjectKeeper? {
        guard bare.place.liesInOwnedTemporary,
              expressions.module.declarations.types.copyability(of: bare.placeType) != .implicit else {
            return nil
        }
        return switch expressions.moveSource(of: bare.place).position {
        case .partOfDestroyed(let id):
            .deinitOf(id)
        case .element:
            .array(temporary: expressions.module.diagnosticText(at: bare.place.root.range))
        case .whole,
            .part:
            nil
        }
    }

    /// What a subject that lends `borrow` gives. A temporary that holds the place lives for as long as the statement's
    /// reference to it.
    private func given(borrowing borrow: borrowing LentPlace, after ended: borrowing EndedLocals) -> Given {
        let shared = SharedSubject(
            text: expressions.module.diagnosticText(at: borrow.place.range),
            canLendForChange: borrowAllowed(for: borrow.place, after: ended) == .mutable,
        )
        return Given(value: borrow.placeExpression(as: .borrow), kind: .refLet, shared: shared)
    }

    /// The strongest borrow of `place` that a subject may take, once the blocks that `ended` tells of have ended.
    private func borrowAllowed(
        for place: borrowing CheckedPlace,
        after ended: borrowing EndedLocals,
    ) -> Position.SubjectBorrow {
        // No borrow outlives the place.
        if ended.contains(place) {
            return .none
        }

        // A place that can't change is lent only shared.
        return expressions.refusal(of: .lend, to: place) == nil ? .mutable : .shared
    }
}
