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
        errors.report(refusal.error, at: refusal.range)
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
            refusal(of: change, to: place.steps, inTemporary: value)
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
        // Only code that names a local changes it, so a hidden one never comes here.
        let declared = names[local]
        guard let name = declared.name else {
            preconditionFailure("no code changes a hidden local")
        }

        // A store may give a whole local its value, and the initialization check says which stores do.
        let isWhole = place.steps.isEmpty
        let isStore = change == .store
        let givesValue = isStore && isWhole

        // A part of what a `&` lends changes only where `mutable` lends it instead.
        if let subject = names.sharedSubject(lentTo: local) {
            return subject.canLendForChange
                ? .changeThroughSharedSubject(name: name, place: subject.text)
                : .changeOfSharedPart(name: name, place: subject.text)
        }

        // A part of a value kept whole stays as it is.
        switch names.keeper(ofPartIn: local) {
        case .deinitOf(let type)?:
            return .changeOfKeptPart(name: name, type: type.name)
        case .array(let temporary)?:
            return .changeOfPartOfTemporary(name: name, temporary: temporary)
        case nil:
            break
        }

        // Judge any other change by how the local is declared.
        return switch declared.kind {
        // Each owns its value or borrows a place for change, so it may change whole or part by part.
        case .var,
            .refVar,
            .parameter(.owned),
            .parameter(.mutable),
            .initSelf:
            nil
        // A `deinit` is destroying its `self`, so a change would be to a value that no code uses again.
        case .deinitSelf:
            changeInDeinit(of: place)
        // A plain method's `self` changes only in a `mutating` one.
        case .parameter(.borrowed) where local == names.selfParameter:
            .changeOfSelfInPlainMethod
        case .parameter(.borrowed):
            .changeOfBorrowedParameter(name: name, type: typeName(of: declared.type))
        // A name that owns its part may change it in place, but no other value may replace it.
        case .ownedPart:
            givesValue ? .reassignedPart(name: name) : nil
        case .let where givesValue,
            .refLet where givesValue:
            nil
        // An assignment into a `let` names its parts, and any other change the `let` itself.
        case .let:
            isStore ? .changeOfPartOfLet(name: name) : .mutableOfLet(name: name)
        case .refLet:
            isWhole ? .mutableOfReferenceLet(name: name) : .changeOfPartOfLet(name: name)
        }
    }

    /// The error for a change of `place`, the `self` of a `deinit` or a part of it, naming the field that holds the
    /// part.
    private func changeInDeinit(of place: borrowing CheckedPlace) -> ErrorCode {
        guard case .field(_, let field, _, _)? = place.steps.first else {
            return .changeOfSelfInDeinit
        }
        return .changeOfFieldInDeinit(field: field.name)
    }

    /// Why code may not change, as `change` says, the place that `steps` lead to in `temporary`.
    private func refusal(
        of change: borrowing PlaceChange,
        to steps: borrowing [CheckedPlaceStep],
        inTemporary temporary: borrowing CheckedExpr,
    ) -> ChangeRefusal {
        // An array's count is fixed by the array's type, whatever holds the array.
        if case .arrayCount(_, _, let nameRange) = temporary.kind {
            return ChangeRefusal(error: .changeOfCount, range: nameRange)
        }

        // A place that something else holds, on some path at least, doesn't end with the statement.
        let named = EndedLocals(names: names).placesLeft(by: temporary)
        if !named.isEmpty {
            return refusal(of: change, to: steps, ofPlaces: named, readBy: temporary)
        }

        // Any other temporary ends with its statement, so a change does nothing, and an address would outlive it.
        let text = module.diagnosticText(at: temporary.range)
        return ChangeRefusal(
            error: change == .address ? .addressOfTemporary(temporary: text) : .assignToTemporary(temporary: text),
            range: temporary.range,
        )
    }

    /// Why code may not change, as `change` says, the place that `steps` lead to from the one that `reader`, the value
    /// of an `unsafe` block or of a branch, names: one of `places`, by the path that the code takes.
    private func refusal(
        of change: borrowing PlaceChange,
        to steps: borrowing [CheckedPlaceStep],
        ofPlaces places: borrowing [CheckedPlace],
        readBy reader: borrowing CheckedExpr,
    ) -> ChangeRefusal {
        // A place that couldn't change where the reader names it either has a reason of its own.
        let changed = places.map { [steps = copy steps] in CheckedPlace(root: $0.root, steps: $0.steps + steps) }
        for place in changed {
            if let refusal = refusal(of: change, to: place) {
                return refusal
            }
        }

        // Code that runs before the reader names the place, or that chooses it, has to stay before the change. Any
        // other reader names one place, whose change takes the `unsafe` around it only where something in it needs one.
        let needsUnsafe = enclosingUnsafe == nil && zip(places, changed).contains { named, changed in
            unsafeOperations.needsUnsafe(at: changed.range, withoutThoseAround: named.range)
        }
        let around: ReadPlaceRemedy = change == .store ? .unsafeStatement : .unsafeCall
        let remedy = reader.remedyInside ?? (needsUnsafe ? around : .withoutUnsafe)

        // Name the reader, which the change goes through.
        return ChangeRefusal(
            error: .changeOfReadPlace(reader: module.diagnosticText(at: reader.range), remedy: remedy),
            range: reader.range,
        )
    }
}

private extension CheckedExpr {
    /// The change inside the branch, or inside the block that runs statements first, that names the place the value
    /// gives. Nil where the source writes the place alone, with nothing but `unsafe` around it.
    var remedyInside: ReadPlaceRemedy? {
        switch kind {
        case .if,
            .match:
            .insideBranch
        // A branch at the block's end lies in the block too.
        case .block(_, let value):
            value?.remedyInside ?? .insideBlock
        default:
            nil
        }
    }
}
