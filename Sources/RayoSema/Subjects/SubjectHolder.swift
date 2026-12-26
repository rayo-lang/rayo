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
    }

    /// Holds what `value`, a subject checked on its own, gives: the value itself, or a reference to a place it lends.
    /// Returns nil after reporting a subject that can't be held.
    func subject(giving value: borrowing CheckedValue) -> HeldSubject? {
        // Find what the subject gives.
        guard let given = given(by: value) else {
            return nil
        }

        // Hold it, and say what the names refer to parts of.
        var subject = held(given.value, kind: given.kind)
        subject?.shared = given.shared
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
            .parameter:
            .move
        }

        // Declare the local under a name that no source can write, checking that it fits on the stack where it holds
        // the value itself. A reference leaves the value in its place, however large it is.
        let name = "$subject\(names.locals.count)"
        let declared = switch partUse {
        case .borrow,
            .lendForChange:
            names.declare(name, type: value.type, kind: copy kind, at: value.range)
        case .move:
            names.declare(name, holding: value.type, givenAt: value.range, kind: copy kind, at: value.range)
        }
        guard let local = declared else {
            return nil
        }

        // Use the local in place of the value from here on.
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

        // Keep what a `&` lends, for the error on a change through the name.
        if let shared = subject.shared {
            names.noteSubject(shared, lentTo: local)
        }
        return local
    }

    /// What `value`, a subject checked on its own, gives, or nil after reporting one that can't be held. `statements`
    /// are those of the `unsafe` blocks that end in it, whose locals end before the statement uses the subject.
    private func given(by value: borrowing CheckedValue, after statements: borrowing [CheckedStmt] = []) -> Given? {
        switch copy value {
        case .typed(let owned):
            return Given(value: owned, kind: .let)
        case .waiting(let mutable as MutablyLentPlace):
            return Given(value: mutable.placeExpression, kind: .refVar)
        case .waiting(let borrow as LentPlace):
            return given(borrowing: borrow)
        case .waiting(let bare as BarePlace):
            let borrow = isOwned(bare.place, by: statements) ? .none : borrowAllowed(for: bare.place)
            let owned = expressions.given(bare, to: position(borrow))
            return owned.map { Given(value: $0, kind: .let) }
        // An `unsafe` block gives what it ends in, after its statements.
        case .waiting(let block as BlockValue):
            return given(by: block.value, after: statements + block.statements).map {
                Given(value: block.block(giving: $0.value), kind: $0.kind, shared: $0.shared)
            }
        default:
            let settled = expressions.settled(copy value, toward: nil, at: position(.none))
            return settled.map { Given(value: $0, kind: .let) }
        }
    }

    /// What a subject that lends `borrow` gives. A temporary that holds the place lives for as long as the statement's
    /// reference to it.
    private func given(borrowing borrow: borrowing LentPlace) -> Given {
        let shared = SharedSubject(
            text: expressions.module.diagnosticText(at: borrow.place.range),
            canLendForChange: borrowAllowed(for: borrow.place) == .mutable,
        )
        return Given(value: borrow.placeExpression(as: .borrow), kind: .refLet, shared: shared)
    }

    /// Whether one of `statements` declares a local that owns the value in `place`.
    private func isOwned(_ place: borrowing CheckedPlace, by statements: borrowing [CheckedStmt]) -> Bool {
        // A name for another place, such as a `ref let`, owns nothing.
        guard case .local(let root, _) = place.root, !names[root].kind.holdsSharedReference else {
            return false
        }

        // Look for the local's declaration.
        return statements.contains { statement in
            if case .binding(root, _, _) = statement {
                true
            } else {
                false
            }
        }
    }

    /// The strongest borrow of `place` that a subject may take.
    private func borrowAllowed(for place: borrowing CheckedPlace) -> Position.SubjectBorrow {
        expressions.refusal(of: .lend, to: place) == nil ? .mutable : .shared
    }
}
