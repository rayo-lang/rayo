import RayoCheckedModule
import RayoDiagnostics
import RayoSource

/// Holds the subject of a statement that names parts of it. How the source writes the subject says how it is held:
/// lent shared with `&`, lent for change with `mutable`, or owned as any other value is.
struct SubjectHolder {
    let expressions: ExpressionChecker
    private var names: NameScopes { expressions.names }
    private var declarations: Declarations { expressions.module.declarations }
    private var errors: ErrorList { expressions.module.errors }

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
            let position = Position.matchSubject(borrowAllowed(for: bare.place))
            return expressions.given(bare, to: position).flatMap { held($0, kind: .let) }
        default:
            let settled = expressions.settled(copy value, toward: nil, at: .matchSubject(.none))
            return settled.flatMap { held($0, kind: .let) }
        }
    }

    /// Declares a hidden local of `kind` for `value`: one that holds the value, or a reference to the place it names.
    func held(_ value: consuming CheckedExpr, kind: consuming LocalKind) -> HeldSubject? {
        // Declare the local under a name that no source can write, checking that it fits on the stack where it holds
        // the value itself. A reference leaves the value in its place, however large it is.
        let name = "$subject\(names.locals.count)"
        let declared = switch copy kind {
        case .refLet, .refVar:
            names.declare(name, type: value.type, kind: copy kind, at: value.range)
        case .let,
            .var,
            .ownedPart,
            .parameter:
            names.declare(name, holding: value.type, givenAt: value.range, kind: copy kind, at: value.range)
        }
        guard let local = declared else {
            return nil
        }

        // Use the local in place of the value from here on.
        return HeldSubject(local: local, value: value, kind: kind)
    }

    /// The subject that borrows what `borrow` lends. A temporary has no place of its own to stay in, so the local
    /// holds it, and still lends its parts to the names.
    private func subject(borrowing borrow: borrowing LentPlace) -> HeldSubject? {
        // Refer to a place that lasts as long as the statement.
        guard borrow.place.liesInTemporary else {
            return held(borrow.placeExpression(as: .borrow), kind: .refLet)
        }

        // Hold a temporary, and lend its parts as a borrowed place's are lent.
        var temporary = held(borrow.placeExpression(as: .lend), kind: .let)
        temporary?.kind = .refLet
        return temporary
    }

    /// The strongest borrow of `place` that a subject may take.
    private func borrowAllowed(for place: borrowing CheckedPlace) -> Position.MatchBorrow {
        expressions.refusal(of: .lend, to: place) == nil ? .mutable : .shared
    }
}
