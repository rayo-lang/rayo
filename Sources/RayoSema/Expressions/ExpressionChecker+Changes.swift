import RayoCheckedModule
import RayoDiagnostics
import RayoSource
import RayoSyntax

extension ExpressionChecker {
    /// Checks the place that `lent` names, which code lends for change as `change` says. Returns nil once it has
    /// reported a mistake in the place, or why code may not change it.
    func changedPlace(_ lent: borrowing Expr, by change: borrowing PlaceChange) -> TypedPlace? {
        // Check all that `lent` names before whether it may change. A place that failed was reported.
        guard let changed = place(lent, as: .value), allows(change, to: changed.place) else {
            return nil
        }
        return changed
    }

    /// Whether code may change `place` as `change` says, reporting why where it may not.
    func allows(_ change: borrowing PlaceChange, to place: borrowing CheckedPlace) -> Bool {
        guard let refusal = refusal(of: change, to: place) else {
            return true
        }
        module.errors.report(refusal.error, at: refusal.range)
        return false
    }

    /// Why code may not change `place` as `change` says, or nil where it may.
    func refusal(of change: borrowing PlaceChange, to place: borrowing CheckedPlace) -> ChangeRefusal? {
        // A `let` field never changes, nor does anything in it, whatever holds it.
        for step in place.steps {
            if case .field(_, let field, let nameRange, _) = step, field.kind == .let {
                return ChangeRefusal(error: .changeOfLetField(field: field.name), range: nameRange)
            }
        }

        // Every other step leaves it to the root.
        return switch place.root {
        case .local(let local, let range):
            refusal(of: change, to: place, in: local).map { ChangeRefusal(error: $0, range: range) }
        case .temporary(let value):
            refusal(of: change, toTemporary: value)
        // The place at a pointer's address may change, whatever holds the pointer.
        case .pointee:
            nil
        }
    }

    /// The error for `change` of `place`, which is `local` or lies in it, or nil where the local lets it change so.
    private func refusal(
        of change: borrowing PlaceChange,
        to place: borrowing CheckedPlace,
        in local: consuming LocalID,
    ) -> ErrorCode? {
        // A store may give a whole local its value, and the initialization check says which stores do.
        let declared = names[local]
        let isWhole = place.steps.isEmpty
        let isStore = change == .store
        let givesValue = isStore && isWhole

        // A part of what a `&` lends changes only where `mutable` lends it instead.
        if let subject = names.sharedSubject(lentTo: local) {
            return subject.canLendForChange
                ? .changeThroughSharedSubject(name: declared.name, place: subject.text)
                : .changeOfSharedPart(name: declared.name, place: subject.text)
        }

        // Judge any other change by how the local is declared.
        return switch declared.kind {
        // Each owns its value or borrows a place for change, so it may change whole or part by part.
        case .var,
            .refVar,
            .parameter(.owned),
            .parameter(.mutable):
            nil
        // A plain method's `self` changes only in a `mutating` one.
        case .parameter(.borrowed) where local == names.selfParameter:
            .changeOfSelfInPlainMethod
        case .parameter(.borrowed):
            .changeOfBorrowedParameter(name: declared.name, type: typeName(of: declared.type))
        // A name that owns its part may change it in place, but no other value may replace it.
        case .ownedPart:
            givesValue ? .reassignedPart(name: declared.name) : nil
        case .let where givesValue,
            .refLet where givesValue:
            nil
        // An assignment into a `let` names its parts, and any other change the `let` itself.
        case .let:
            isStore ? .changeOfPartOfLet(name: declared.name) : .mutableOfLet(name: declared.name)
        case .refLet:
            isWhole ? .mutableOfReferenceLet(name: declared.name) : .changeOfPartOfLet(name: declared.name)
        }
    }

    /// Why code may not change `temporary` or a part of it as `change` says.
    private func refusal(
        of change: borrowing PlaceChange,
        toTemporary temporary: borrowing CheckedExpr,
    ) -> ChangeRefusal {
        // An array's count is fixed by the array's type, whatever holds the array.
        if case .arrayCount(_, _, let nameRange) = temporary.kind {
            return ChangeRefusal(error: .changeOfCount, range: nameRange)
        }

        // Any other temporary ends with its statement, so a change does nothing, and an address would outlive it.
        let text = module.diagnosticText(at: temporary.range)
        return ChangeRefusal(
            error: change == .address ? .addressOfTemporary(temporary: text) : .assignToTemporary(temporary: text),
            range: temporary.range,
        )
    }
}
