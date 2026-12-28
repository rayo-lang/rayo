import RayoCheckedModule
import RayoDiagnostics
import RayoSource

extension ExpressionChecker {
    /// The value of `place`, which the source writes at `range`, as an operand takes it: a temporary's own value, or
    /// the place's, as a bare place given to an operand gives it.
    func value(at place: consuming TypedPlace, writtenAt range: borrowing SourceLocation) -> CheckedExpr? {
        // The whole of a temporary is the value it holds.
        if place.place.steps.isEmpty, case .temporary(let value) = place.place.root {
            return value
        }

        // Any other place is given to an operand.
        return given(BarePlace(place: place.place, placeType: place.type, range: range), to: .operand)
    }

    /// `bare` as `position` takes it, with the error the position gives it reported, or nil where the position refuses
    /// it.
    func given(_ bare: borrowing BarePlace, to position: borrowing Position) -> CheckedExpr? {
        // A place in a temporary, such as `makeEnemy().pos`, is a value, which the position takes or refuses as it
        // does any other.
        if bare.place.liesInTemporary,
           !takesValue(at: bare.range, inTemporaryAt: bare.place.root.range, by: position) {
            return nil
        }

        // Report what the position can't take of the place, and use the place as the position does.
        let taking = position.taking(given(bare.place, of: bare.placeType))
        if let error = taking.error {
            report(error, at: bare.range)
        }
        return taking.use.map(bare.expression)
    }

    /// `value`, which no local holds, as `position` takes it, with what the position can't take of it reported. A
    /// parameter that borrows its argument for change takes only a place lent with `mutable`, so it refuses the value,
    /// and gives nil.
    func taken(_ value: consuming CheckedExpr, by position: borrowing Position) -> CheckedExpr? {
        takesValue(at: value.range, inTemporaryAt: value.range, by: position) ? value : nil
    }

    /// Whether `position` takes a value that no local holds, which the source writes at `range` and which lies in the
    /// temporary the source writes at `temporary`, reporting what the position can't take of it.
    private func takesValue(
        at range: borrowing SourceLocation,
        inTemporaryAt temporary: borrowing SourceLocation,
        by position: borrowing Position,
    ) -> Bool {
        switch position.takingValue(heldBy: { [temporary = copy temporary] in module.diagnosticText(at: temporary) }) {
        case .takes(let error):
            if let error {
                errors.report(error, at: copy range)
            }
            return true
        case .refused(let error):
            errors.report(error, at: copy temporary)
            return false
        }
    }

    /// `place`, which holds a value of `type`, as a position is given it.
    private func given(_ place: borrowing CheckedPlace, of type: borrowing RayoType) -> GivenPlace {
        // Name the place and its type for an error, only where one asks.
        let (range, type) = (place.range, copy type)
        return GivenPlace(
            copyability: module.declarations.types.copyability(of: type),
            holdsEnum: module.declarations.types.enumeration(type) != nil,
            source: moveSource(of: place),
            spelling: { module.diagnosticText(at: range) },
            typeName: { typeName(of: type) },
        )
    }

    /// What decides whether code may move the value out of `place`.
    private func moveSource(of place: borrowing CheckedPlace) -> MoveSource {
        let liesInElement = place.steps.contains {
            if case .element = $0 {
                true
            } else {
                false
            }
        }
        return MoveSource(holder: holder(of: place), liesInElement: liesInElement)
    }

    /// What holds `place`, which decides, with whether it lies in an element, whether code may move its value out.
    private func holder(of place: borrowing CheckedPlace) -> MoveSource.Holder {
        switch place.root {
        case .local(let local, _):
            .local(names[local].kind)
        case .temporary:
            .temporary
        case .pointee:
            .pointee
        }
    }

    /// Reports `error` at `range`, keeping the body's meaning where the error says it does.
    private func report(_ error: consuming PlaceError, at range: consuming SourceLocation) {
        if error.keepsMeaning {
            errors.reportKeepingMeaning(error.code, at: range)
        } else {
            errors.report(error.code, at: range)
        }
    }

    /// What a statement writes before `value`, which no code uses, to drop it, or nil where it lies in a place that
    /// code can neither copy it from nor move it out of.
    func dropMark(of value: borrowing CheckedExpr) -> DropMark? {
        // `_ =` takes a value that no place holds as it stands. An `if` that ends in places is dropped as it stands
        // too, since `consume` and `copy` take a place, and `_ =` names the mark each branch needs.
        guard case .place(let place, _) = value.kind else {
            return .bare
        }

        // A place needs the mark that fits what holds it.
        let copyability = module.declarations.types.copyability(of: value.type)
        return moveSource(of: place).dropMark(ofValueCopied: copyability)
    }

    /// Whether a value of `type` can be copied, reporting the copy at `range` where the type is move-only, and naming
    /// what makes it so.
    func canCopy(_ type: borrowing RayoType, at range: borrowing SourceLocation) -> Bool {
        // A copyable type has no part to blame.
        guard let part = module.declarations.types.moveOnlyPart(of: type) else {
            return true
        }

        // Any other is reported with the part.
        let blamed = typeName(of: .named(.structure(part.type)))
        let cause = MoveOnlyCause(path: part.path, type: blamed, reason: part.reason)
        errors.report(.copyOfMoveOnly(type: typeName(of: copy type), cause: cause), at: copy range)
        return false
    }

    /// `lent`, a `&` of a place, as it stands where a position expects what `expected` names. The argument of a
    /// parameter that borrows, and a `ref let`'s value, take the place itself, where a local holds it. Reports the `&`
    /// anywhere else.
    func lent(_ lent: borrowing LentPlace, to expected: borrowing Expectation) -> CheckedExpr? {
        switch expected.position {
        case .argument(let parameter):
            self.lent(lent, to: parameter, expected)

        case .referenceDeclaration:
            heldPlace(of: lent, fitting: expected, as: .borrow)

        // A `ref var`, which is reported as unsupported, takes any `&`, so it reports nothing more.
        case .mutableReferenceDeclaration:
            referenceFitted(lent.placeExpression(as: .borrow), to: expected)

        // Nor does a declaration of `_`, which is reported, and declares nothing to hold the reference.
        case .unnamedDeclaration:
            referenceFitted(lent.placeExpression(as: .lend), to: expected)

        // A `let` or a `var` would hold the reference as a value.
        case .ownerDeclaration(let keyword):
            refused(.unsupportedHeldReference(keyword: keyword), at: lent.range)

        // No other position takes a reference.
        case .consumedReceiver,
            .assignment,
            .drop,
            .returned,
            .arrayElement,
            .statement,
            .operand,
            .matchSubject,
            .loopSubject:
            refused(.unsupportedReference, at: lent.range)
        }
    }

    /// `lent`, a `&` of a place, as the argument of `parameter`, of the type `expected` names. A parameter that
    /// borrows takes the place itself, where a local holds it. One that owns its argument reports the `&`, since
    /// nothing written says whether the call copies the place's value or moves it, and one that borrows it for change
    /// reports it as a place written without its `mutable`.
    private func lent(
        _ lent: borrowing LentPlace,
        to parameter: borrowing ArgumentParameter,
        _ expected: borrowing Expectation,
    ) -> CheckedExpr? {
        switch parameter.convention {
        case .borrowed:
            heldPlace(of: lent, fitting: expected, as: .lend)
        case .owned:
            refused(
                .referenceToOwnedParameter(name: parameter.callee, type: typeName(of: expected.type)),
                at: lent.range,
            )
        case .mutable:
            lent.barePlace.settled(expecting: expected, by: self)
        }
    }

    /// The type of `parameter`, which takes a value of `type`, as an error names it: after the reference the
    /// parameter takes, such as `mutable &Enemy`.
    private func spelling(of parameter: borrowing ArgumentParameter, _ type: borrowing RayoType) -> String {
        parameter.convention.reference + "\(typeName(of: type))"
    }

    /// `lent`, a `mutable` of a place, where a position expects what `expected` names. A parameter that borrows its
    /// argument for change, and a `ref var`, take the place. Any other parameter reports the `mutable` with the type
    /// it takes, and any other position reports it as unsupported.
    func mutablyLent(_ lent: borrowing MutablyLentPlace, to expected: borrowing Expectation) -> CheckedExpr? {
        switch expected.position {
        case .argument(let parameter) where parameter.convention == .mutable:
            referenceFitted(lent.placeExpression, to: expected)
        // The `ref var` itself is reported as unsupported, and a declaration of `_` for its name, so the place reports
        // nothing more.
        case .mutableReferenceDeclaration, .unnamedDeclaration:
            referenceFitted(lent.placeExpression, to: expected)
        case .argument(let parameter):
            refused(
                .mutableToNonMutableParameter(name: parameter.callee, type: spelling(of: parameter, expected.type)),
                at: lent.range,
            )
        // No other position takes a mutable reference.
        case .consumedReceiver,
            .ownerDeclaration,
            .referenceDeclaration,
            .assignment,
            .drop,
            .returned,
            .arrayElement,
            .statement,
            .operand,
            .matchSubject,
            .loopSubject:
            refused(.unsupportedMutableReference, at: lent.range)
        }
    }

    /// The place that `lent` lends, as a value of the type `expected` names that its position makes `use` of, where no
    /// temporary holds it. A `&` of a temporary is reported as unsupported.
    private func heldPlace(
        of lent: borrowing LentPlace,
        fitting expected: borrowing Expectation,
        as use: consuming PlaceUse,
    ) -> CheckedExpr? {
        // Lending a temporary isn't supported, so report the `&`.
        guard !lent.place.liesInTemporary else {
            return refused(.unsupportedLentValue, at: lent.range)
        }

        // Any other place is lent as it stands, where its type fits.
        return referenceFitted(lent.placeExpression(as: use), to: expected)
    }

    /// Reports `code` at `range`, where a position refuses the value the source writes there, and returns nil in its
    /// place.
    private func refused(_ code: consuming ErrorCode, at range: consuming SourceLocation) -> CheckedExpr? {
        errors.report(code, at: range)
        return nil
    }
}
