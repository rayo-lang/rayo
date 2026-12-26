import RayoCheckedModule
import RayoSource

/// Holds the subject of a statement that names parts of it. How the source writes the subject says how it is held:
/// lent shared with `&`, lent for change with `mutable`, or owned as any other value is.
struct SubjectHolder {
    let expressions: ExpressionChecker
    /// The position that the statement's subject stands in, given the strongest borrow that it accepts.
    let position: @Sendable (Position.SubjectBorrow) -> Position
    private var names: NameScopes { expressions.names }

    /// Holds what `value`, a subject checked on its own, gives: the value itself, or a reference to a place it lends.
    /// Returns nil after reporting a subject that can't be held.
    func subject(giving value: borrowing CheckedValue) -> HeldSubject? {
        switch copy value {
        case .typed(let owned):
            return held(consume owned, kind: .let)
        case .waiting(let mutable as MutablyLentPlace):
            return held(mutable.placeExpression, kind: .refVar)
        case .waiting(let borrow as LentPlace):
            return subject(borrowing: borrow)
        case .waiting(let bare as BarePlace):
            let owned = expressions.given(bare, to: position(borrowAllowed(for: bare.place)))
            return owned.flatMap { held($0, kind: .let) }
        default:
            let settled = expressions.settled(copy value, toward: nil, at: position(.none))
            return settled.flatMap { held($0, kind: .let) }
        }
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

    /// The subject that borrows what `borrow` lends. A temporary has no place of its own to stay in, so the local
    /// holds it, and still lends its parts to the names.
    private func subject(borrowing borrow: borrowing LentPlace) -> HeldSubject? {
        // Refer to a place that lasts as long as the statement, or hold a temporary and lend its parts as that place's
        // are lent.
        let isTemporary = borrow.place.liesInTemporary
        let use = isTemporary ? PlaceUse.lend : .borrow
        var subject = held(borrow.placeExpression(as: use), kind: isTemporary ? .let : .refLet)
        subject?.partUse = .borrow

        // Say what the names refer to parts of.
        subject?.shared = SharedSubject(
            text: expressions.module.diagnosticText(at: borrow.place.range),
            canLendForChange: borrowAllowed(for: borrow.place) == .mutable,
        )
        return subject
    }

    /// The strongest borrow of `place` that a subject may take.
    private func borrowAllowed(for place: borrowing CheckedPlace) -> Position.SubjectBorrow {
        expressions.refusal(of: .lend, to: place) == nil ? .mutable : .shared
    }
}
