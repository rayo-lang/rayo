import RayoCheckedModule
import RayoDiagnostics
import RayoSource
import RayoSyntax

/// Checks expressions: the names they use, their operators' operands, and the types they give.
struct ExpressionChecker {
    let module: ModuleChecker
    let names: NameScopes
    /// Where a run of the body being checked can go.
    let reachability: Reachability
    /// Where a `return`, a `break` and a `continue` in the code being checked leave for.
    let jumps: JumpTargets
    /// Whether the code being checked lies inside `unsafe`, which an operation the compiler can't check needs.
    let isInsideUnsafe: Bool

    private var errors: ErrorList { module.errors }

    /// A checker of the expressions in the body of a loop that the code being checked holds.
    var insideLoop: ExpressionChecker {
        ExpressionChecker(
            module: module,
            names: names,
            reachability: reachability,
            jumps: jumps.insideLoop,
            isInsideUnsafe: isInsideUnsafe,
        )
    }

    /// A checker of the expressions inside an `unsafe` block, or after `unsafe`, that the code being checked holds.
    var insideUnsafe: ExpressionChecker {
        ExpressionChecker(module: module, names: names, reachability: reachability, jumps: jumps, isInsideUnsafe: true)
    }

    /// Reports `operation`, which the source writes at `range`, where it lies outside `unsafe`. The code keeps its
    /// meaning, so the stages after checking still report what they find in it.
    func requireUnsafe(for operation: String, at range: SourceLocation) {
        if !isInsideUnsafe {
            errors.reportKeepingMeaning(.needsUnsafe(operation: operation), at: range)
        }
    }

    /// Whether a value of `pointee` takes memory, which `operation`, written at `range`, needs to reach such a value
    /// at an address, or to step from one to the next, reporting it where it takes none.
    func takesMemory(_ pointee: RayoType, for operation: String, at range: SourceLocation) -> Bool {
        if module.declarations.types.takesMemory(pointee) {
            return true
        }
        errors.report(.emptyPointee(operation: operation, type: typeName(of: pointee)), at: range)
        return false
    }

    /// The name an error gives `type`.
    func typeName(of type: RayoType) -> TypeName {
        module.declarations.typeName(of: type)
    }

    /// Checks `expr` as the value of a position that expects what `expected` names of it. An untyped value takes the
    /// expected type where it can settle to it, and its default type where it can't.
    func check(_ expr: Expr, expecting expected: Expectation) -> CheckedExpr? {
        // A value that failed was reported.
        guard let value = value(of: expr) else {
            return nil
        }
        return settled(value, expecting: expected)
    }

    /// Checks `expr` as the value of `position`, which expects no type of it.
    func check(_ expr: Expr, at position: Position) -> CheckedExpr? {
        // A value that failed was reported.
        guard let value = value(of: expr) else {
            return nil
        }
        return settled(value, toward: nil, at: position)
    }

    /// Checks `expr` as the value of `position`, which expects `type` of it where the type is known.
    func check(_ expr: Expr, expecting type: RayoType?, at position: Position) -> CheckedExpr? {
        guard let type else {
            return check(expr, at: position)
        }
        return check(expr, expecting: Expectation(type, at: position))
    }

    /// Checks `expr` on its own, leaving it to wait for its position where it is an untyped value, an array literal,
    /// an implicit member, a place written bare, an `if`, a `&` or a `mutable`.
    func value(of expr: borrowing Expr) -> CheckedValue? {
        // Check the inner operation while keeping the entire expression's location for diagnostics.
        switch expr.unparenthesized.kind {
        case .parenthesized:
            preconditionFailure("unparenthesized expressions cannot start with a grouping node")

        // The surrounding expression determines which integer type must hold the literal.
        case .intLiteral(let magnitude):
            .waiting(UntypedValue.integer(magnitude: magnitude, isNegative: false, range: expr.location))

        // `-` is untyped where its operand is, and `!` is a Bool.
        case .unary(let op, let operand):
            unary(op, operand, in: expr.location)

        // A binary operator is untyped where it is arithmetic and both its operands are.
        case .binary(let op, let left, let right):
            binary(op, left, right, in: expr.location)

        // `true` and `false` are Bools.
        case .boolLiteral(let value):
            .typed(CheckedExpr(kind: .boolLiteral(value), type: .bool, range: expr.location))

        // The surrounding expression determines how to access a local or an array element.
        case .name(.unqualified, _),
            .element:
            barePlaceValue(of: copy expr)

        // A leading dot leaves the member's type to the surrounding expression.
        case .name(.implicit, let identifier):
            implicitMember(identifier, in: expr.location)

        // An explicit base can name an enum type or a value with a property.
        case .name(.explicit(let base), let identifier):
            qualifiedMember(identifier, of: base, in: expr.location)

        // Resolve the callee and check its arguments.
        case .call(let callee, let arguments):
            CallChecker(expressions: self).call(callee, arguments, in: expr.location)

        // A `copy` copies the value of the place it names, and covers the whole `copy place`.
        case .copy(let copied):
            place(copied, under: self).map {
                .typed(CheckedExpr(kind: .copy($0.place), type: $0.type, range: expr.location))
            }

        // A `consume` moves the value out of the place it names, and covers the whole `consume place`.
        case .consume(let consumed):
            place(consumed, under: self).map {
                .typed(CheckedExpr(kind: .consume($0.place), type: $0.type, range: expr.location))
            }

        // A `&` lends the place it names, and waits for its position to say whether it takes the place lent.
        case .reference(let lent):
            place(lent, under: self).map {
                .waiting(LentPlace(place: $0.place, placeType: $0.type, range: expr.location))
            }

        // So does a `mutable`, which lends the place for change.
        case .mutableReference(let lent):
            mutablyLentValue(of: lent, in: expr.location, isLentForAddress: false)

        // An `if` read for its value gives the value of the branch that runs, so its branches' values wait for its
        // position as the `if` does.
        case .if(let ifExpr):
            IfChecker(expressions: self).value(of: ifExpr, in: expr.location).map { .waiting($0) }
        case .when(let match):
            WhenChecker(expressions: self, range: expr.location).value(of: match)

        // `unsafe` before an expression is an `unsafe` block around it, which runs no statements.
        case .unsafe(let operand):
            unsafeValue(of: operand, in: expr.location) { $0.value(of: $1) }

        // An `unsafe` block used for its value gives the value of the expression it ends in.
        case .unsafeBlock(let unsafeBlock):
            UnsafeBlockChecker(expressions: insideUnsafe).value(of: unsafeBlock.block, in: expr.location) {
                $0.value(of: $1)
            }

        // An array literal waits for its position to give it a type, which its elements settle to.
        case .arrayLiteral(let elements):
            arrayLiteral(of: elements, in: expr.location)
        }
    }

    /// Checks `expression`, which names a place, and leaves the place to wait for its position.
    private func barePlaceValue(of expression: consuming Expr) -> CheckedValue? {
        // The value covers the whole expression, parentheses included. A place that failed was reported.
        let location = expression.location
        return place(consume expression, under: self).map {
            .waiting(BarePlace(place: $0.place, placeType: $0.type, range: location))
        }
    }

    private func implicitMember(
        _ identifier: borrowing Identifier,
        in location: consuming SourceLocation
    ) -> CheckedValue {
        let reference = ImplicitMember(name: identifier.text, nameRange: location, arguments: nil, range: location)
        return .waiting(consume reference)
    }

    /// A qualified name can select an enum case or access a property on a value.
    private func qualifiedMember(
        _ identifier: borrowing Identifier,
        of base: consuming Expr,
        in location: consuming SourceLocation,
    ) -> CheckedValue? {
        // A case of an enum settles toward the enum that the base names.
        if let type = enumType(ofCase: identifier.text, on: base) {
            let reference = ImplicitMember(
                name: identifier.text,
                nameRange: identifier.location,
                arguments: nil,
                range: consume location,
            )
            return reference.settled(toward: type, by: self).map { .typed($0) }
        }

        // Any other name is a member of the base's value.
        return member(
            named: identifier.text,
            at: identifier.location,
            of: consume base,
            in: consume location,
            under: self,
            holdsParts: false,
        )
    }

    /// Checks `expr` on its own as the argument of `ptr(to:)`, as `value(of:)` does any other, but for a `mutable` of a
    /// temporary, bare or inside `unsafe`, which is refused as an address that would outlive the temporary.
    func addressedValue(of expr: borrowing Expr) -> CheckedValue? {
        switch expr.unparenthesized.kind {
        case .mutableReference(let lent):
            mutablyLentValue(of: lent, in: expr.location, isLentForAddress: true)
        // `unsafe`, and an `unsafe` block's last expression, give on the place a `mutable` in them lends, so that
        // place is lent for its address all the same.
        case .unsafe(let operand):
            unsafeValue(of: operand, in: expr.location) { $0.addressedValue(of: $1) }
        case .unsafeBlock(let unsafeBlock):
            UnsafeBlockChecker(expressions: insideUnsafe).value(of: unsafeBlock.block, in: expr.location) {
                $0.addressedValue(of: $1)
            }
        default:
            value(of: expr)
        }
    }

    /// `unsafe operand`, written at `range`: an `unsafe` block around the operand that runs no statements. `check`
    /// checks the operand with the checker of the code inside `unsafe`.
    private func unsafeValue(
        of operand: Expr,
        in range: SourceLocation,
        checking check: (ExpressionChecker, Expr) -> CheckedValue?,
    ) -> CheckedValue? {
        check(insideUnsafe, operand).map { .waiting(BlockValue(statements: [], value: $0, range: range)) }
    }

    /// `mutable lent`, written at `range`, waiting for its position. A `&` as `lent` is reported, since the reference
    /// it makes is a temporary, and so is a place that isn't changeable, wherever the `mutable` stands. The flag says
    /// whether the place is lent to `ptr(to:)`, which gives its address.
    private func mutablyLentValue(
        of lent: borrowing Expr,
        in range: consuming SourceLocation,
        isLentForAddress: borrowing Bool,
    ) -> CheckedValue? {
        switch lent.unparenthesized.kind {
        case .reference(let operand):
            mutableOfReference(operand, referenceRange: lent.location, in: range)
        default:
            MutablyLentPlaceRules(expressions: self, isLentForAddress: isLentForAddress).changedPlace(lent).map {
                .waiting(MutablyLentPlace(place: $0.place, placeType: $0.type, range: range))
            }
        }
    }

    /// Reports `mutable &operand` at `range`, naming the `mutable` of its place to write, and gives nil. A `&`, at
    /// `referenceRange`, of a value that no local holds is reported as unsupported.
    private func mutableOfReference(
        _ operand: borrowing Expr,
        referenceRange: borrowing SourceLocation,
        in range: borrowing SourceLocation,
    ) -> CheckedValue? {
        // A place that failed was reported.
        guard let lentPlace = place(operand, under: self) else {
            return nil
        }

        // A reference to a temporary isn't supported at all.
        guard !lentPlace.place.liesInTemporary else {
            module.errors.report(.unsupportedLentValue, at: referenceRange)
            return nil
        }

        // Any other says to lend the place itself.
        let placeName = module.diagnosticText(at: lentPlace.place.range)
        module.errors.report(.mutableOfReference(place: placeName), at: range)
        return nil
    }

    /// Settles `value` toward `type`, where it waits for one, as `position` takes it, reporting what the position can't
    /// take of it as the source writes it.
    func settled(_ value: CheckedValue, toward type: RayoType?, at position: Position) -> CheckedExpr? {
        switch value {
        case .typed(let typed):
            taken(typed, by: position)
        case .waiting(let waiting):
            waiting.settled(toward: type, at: position, by: self)
        }
    }

    /// Reports the errors of each of `values` that waits for a type, where the expression that holds them fails for
    /// another reason and so never settles them.
    func reportSettlingErrors(of values: [CheckedValue?]) {
        for case .waiting(let waiting)? in values {
            waiting.reportErrors(by: self)
        }
    }

    /// Settles `value` to the type `expected` names, reporting where it can't take that type.
    func settled(_ value: CheckedValue, expecting expected: Expectation) -> CheckedExpr? {
        switch value {
        case .typed(let typed):
            fitted(typed, to: expected)
        case .waiting(let waiting):
            waiting.settled(expecting: expected, by: self)
        }
    }

    /// Makes `value` stand where a position expects what `expected` names, reporting its mismatch where it can't, and
    /// what the position can't take of it as the source writes it.
    func fitted(_ value: CheckedExpr, to expected: Expectation) -> CheckedExpr? {
        typeFitted(value, to: expected).flatMap { taken($0, by: expected.position) }
    }

    /// `value` as a value of the type `expected` names, or nil, with its mismatch reported, where it is of another
    /// type.
    private func typeFitted(_ value: CheckedExpr, to expected: Expectation) -> CheckedExpr? {
        guard let fitted = TypeFit.fitted(value, to: expected.type) else {
            reportMismatch(of: value.type, at: value.range, expected, isPlace: false)
            return nil
        }
        return fitted
    }

    /// `place`, a place that a position refers to or is lent, where it fits the type `expected` names, or nil, with
    /// its mismatch reported, where it holds another type.
    func referenceFitted(_ place: CheckedExpr, to expected: Expectation) -> CheckedExpr? {
        guard TypeFit.placeFits(place.type, expected.type) else {
            reportMismatch(of: place.type, at: place.range, expected, isPlace: true)
            return nil
        }
        return place
    }

    /// Whether a value of `type`, which the source gives at `range` but no expression holds, such as the Void a
    /// branch ends in, fits the type `expected` names, reporting its mismatch when it doesn't.
    func fits(_ type: RayoType, at range: SourceLocation, _ expected: Expectation) -> Bool {
        if TypeFit.fits(type, expected.type) {
            return true
        }
        reportMismatch(of: type, at: range, expected, isPlace: false)
        return false
    }

    /// Reports a value or a place of `type` at `range` that doesn't fit the type `expected` names: with the position's
    /// own error, else the conversion to write for an integer value, else a plain mismatch. A place gets no conversion
    /// to write, since the position takes the place itself.
    func reportMismatch(of type: RayoType, at range: SourceLocation, _ expected: Expectation, isPlace: Bool) {
        let (expectedName, found) = (typeName(of: expected.type), typeName(of: type))
        let code: ErrorCode = if let mismatch = expected.mismatch {
            mismatch(expectedName, found)
        } else if !isPlace && type.isInteger && expected.type.isInteger {
            .integerDoesntWiden(found: found, expected: expectedName)
        } else {
            .typeMismatch(expected: expectedName, found: found)
        }
        errors.report(code, at: range)
    }

    /// Checks each of `elements`, those of the array literal at `range`, on its own, so that each settles to the
    /// element type of the array the literal settles to.
    private func arrayLiteral(of elements: [Expr], in range: SourceLocation) -> CheckedValue? {
        // Every element is checked, so each one's errors are reported, before any failure fails the literal.
        let values = elements.map { value(of: $0) }
        let checked = values.compactMap { $0 }
        // An element that failed was reported, and the others' literals are settled for their own errors.
        guard checked.count == values.count else {
            reportSettlingErrors(of: values)
            return nil
        }
        return capped(ArrayLiteral(elements: checked, range: range)).map(CheckedValue.waiting)
    }

    /// `literal`, where no type it settles to nests array types past their cap. One past the cap is reported, with its
    /// elements' own errors, and fails, so the literals around it fail unreported.
    private func capped(_ literal: ArrayLiteral) -> ArrayLiteral? {
        let limit = NestingKind.arrayType.maximumDepth
        guard literal.arrayLevels <= limit else {
            errors.report(.nestingTooDeep(limit: limit), at: literal.range)
            reportSettlingErrors(of: literal.elements)
            return nil
        }
        return literal
    }

    /// Checks `op operandExpr`, which is untyped where `op` is `-` and its operand is untyped.
    private func unary(_ op: UnaryOperator, _ operandExpr: Expr, in range: SourceLocation) -> CheckedValue? {
        switch op {
        case .negate:
            negation(of: operandExpr, in: range)
        case .not:
            not(operandExpr, in: range)
        }
    }

    /// Negates integer literals before choosing their type so the smallest signed value fits.
    private func negation(of operandExpr: consuming Expr, in range: consuming SourceLocation) -> CheckedValue? {
        guard let operand = value(of: consume operandExpr) else {
            return nil
        }

        return switch operand {
        case .waiting(let untyped as UntypedValue):
            .waiting(untyped.negated(at: range))
        case .typed(let typed):
            negation(of: typed, in: range)
        case .waiting:
            settled(operand, toward: nil, at: .operand).flatMap {
                negation(of: $0, in: range)
            }
        }
    }

    /// A signed operand keeps its type after negation.
    private func negation(of operand: consuming CheckedExpr, in range: consuming SourceLocation) -> CheckedValue? {
        // Negating an unsigned value overflows for every value but 0, so only a signed type has `-`.
        guard operand.type.isSigned else {
            errors.report(
                .signedOperand(op: UnaryOperator.negate.rawValue, found: typeName(of: operand.type)),
                at: range,
            )
            return nil
        }
        let type = operand.type
        return .typed(CheckedExpr(kind: .unary(.negate, consume operand), type: type, range: consume range))
    }

    /// Checks `!operandExpr`, which takes a Bool, a type no untyped value fits.
    private func not(_ operandExpr: Expr, in range: SourceLocation) -> CheckedValue? {
        let operand = check(operandExpr, expecting: Expectation(.bool, at: .operand))
        return operand.map { .typed(CheckedExpr(kind: .unary(.not, $0), type: .bool, range: range)) }
    }

    /// Checks `leftExpr op rightExpr`, which is untyped where it is arithmetic on two untyped operands.
    private func binary(
        _ op: borrowing BinaryOperator,
        _ leftExpr: borrowing Expr,
        _ rightExpr: borrowing Expr,
        in range: consuming SourceLocation,
    ) -> CheckedValue? {
        // Both operands are checked, so each one's errors are reported, before the operator is.
        let left = value(of: leftExpr)
        let right = value(of: rightExpr)

        // An operand that failed was reported already, and the other one's literals are settled for their own errors.
        guard let left, let right else {
            reportSettlingErrors(of: [left, right])
            return nil
        }

        // Arithmetic on two untyped operands gives a value of their type, so it is untyped too.
        let operation = BinaryOperation(copy op)
        if case .waiting(let untypedLeft as UntypedValue) = left,
           case .waiting(let untypedRight as UntypedValue) = right,
           case .computed(.arithmetic(let arithmetic)) = operation {
            return .waiting(UntypedValue.arithmetic(arithmetic, untypedLeft, untypedRight, range: range))
        }

        // Otherwise an untyped operand takes the type of the typed one beside it, which every operator takes on both
        // sides, or its default type where it can't settle to that type or both operands are untyped. An operand that
        // failed was reported.
        let settledLeft = settled(left, toward: right.type, at: .operand)
        let settledRight = settled(right, toward: left.type, at: .operand)
        guard let settledLeft, let settledRight else {
            return nil
        }

        // `&&` and `||` take Bools alone, and every other operator computes on both values.
        let result = switch operation {
        case .shortCircuit(let decided):
            shortCircuit(decided, settledLeft, settledRight, spelled: op.rawValue, in: range)
        case .computed(let computing):
            computed(
                computing,
                settledLeft,
                settledRight,
                from: leftExpr,
                rightExpr,
                spelled: op.rawValue,
                in: range,
            )
        }
        return result.map {
            .typed($0)
        }
    }

    /// Checks `left op right`, whose operands the source writes as `leftExpr` and `rightExpr`, and whose operator it
    /// `spelled` as written.
    private func computed(
        _ op: consuming CheckedBinaryOperator,
        _ left: consuming CheckedExpr,
        _ right: consuming CheckedExpr,
        from leftExpr: borrowing Expr,
        _ rightExpr: borrowing Expr,
        spelled: borrowing String,
        in range: consuming SourceLocation,
    ) -> CheckedExpr? {
        // Two values of an enum compare by their tags where the enum has no payload to compare, or where one of them
        // is written as a case without one.
        let type = left.type
        if op == .comparison(.equal) || op == .comparison(.notEqual), type == right.type,
           let enumeration = module.declarations.types.enumeration(type),
           !enumeration.hasPayload || isEmptyCase(leftExpr, of: type) || isEmptyCase(rightExpr, of: type) {
            guard let leftTag = tag(of: left, enumeration), let rightTag = tag(of: right, enumeration) else {
                return nil
            }
            return CheckedExpr(kind: .binary(op, leftTag, rightTag), type: .bool, range: range)
        }

        // Any other operands must be of the types that the operator takes.
        return binary(op, left, right, spelled: spelled, in: range)
    }

    /// Whether `expression` names a case of the enum `type` that has no payload.
    private func isEmptyCase(_ expression: borrowing Expr, of type: borrowing RayoType) -> Bool {
        // Only a name can be a case's.
        guard case .name(let qualification, let identifier) = expression.unparenthesized.kind else {
            return false
        }

        // A case can use the expected type or name its type explicitly.
        switch qualification {
        case .unqualified:
            return false
        case .implicit:
            break
        case .explicit(let base):
            guard names.type(namedBy: base) != nil else {
                return false
            }
        }

        // Find the member that the enum has of the name.
        guard case .statics(let statics)? = module.declarations.typeMember(named: identifier.text, of: copy type) else {
            return false
        }
        return statics.enumCase?.isEmpty ?? false
    }

    /// The tag of `value`, an enum of `type`, or nil after reporting a value too large for the stack.
    private func tag(of value: consuming CheckedExpr, _ type: borrowing EnumType) -> CheckedExpr? {
        // Read the tag where a lent value lies, and put any other value in a temporary first.
        let place: CheckedPlace? = if case .place(let source, .lend) = value.kind {
            source
        } else {
            temporary(holding: value)?.place
        }

        // A value that no temporary can hold was reported.
        guard let place else {
            return nil
        }
        return CheckedExpr(kind: .discriminant(consume place), type: .scalar(type.tag), range: value.range)
    }

    /// Checks an expression that names a place, such as `e.stats.hp` or `e.party[i]`, under the rules of the position
    /// it stands in: first where the place starts, then each field or element it goes into. Returns nil once it has
    /// reported a mistake in any of them.
    func place(_ expr: borrowing Expr, under rules: borrowing some PlaceRules) -> TypedPlace? {
        place(expr, under: rules, holdsParts: false)
    }

    /// The temporary that holds `value`, as a place, or nil after reporting a value too large for the stack, where a
    /// temporary lies.
    func temporary(holding value: borrowing CheckedExpr) -> TypedPlace? {
        // A value too large for the stack was reported.
        guard let held = module.declarations.fittingOnStack(value, reporting: errors) else {
            return nil
        }

        // The place is the value whole.
        return (CheckedPlace(root: .temporary(held)), held.type)
    }

    /// The enum that `base` names, where `name` is one of its cases, or may be one that failed to parse. A qualified
    /// case such as `State.idle` produces a value even when it starts a longer expression.
    private func enumType(ofCase name: borrowing String, on base: borrowing Expr) -> RayoType? {
        // Only an enum has cases.
        guard let type = names.type(namedBy: base), module.declarations.types.enumeration(type) != nil else {
            return nil
        }

        // Find what the enum has of the name.
        return switch module.declarations.typeMember(named: name, of: type) {
        case .statics(let statics)?:
            statics.enumCase == nil ? nil : type
        case .failed?:
            type
        case .initializers?,
            nil:
            nil
        }
    }

    /// Checks an expression that names a place under the given rules. The flag says whether the place goes on into
    /// a field or an element of it, as the base of a longer place does.
    private func place(
        _ expr: borrowing Expr,
        under rules: borrowing some PlaceRules,
        holdsParts: borrowing Bool,
    ) -> TypedPlace? {
        switch expr.unparenthesized.kind {
        // A member names a field of the place its base names, or a value property, whose value the rules may let a
        // place hold.
        case .name(.explicit(let base), let identifier):
            if enumType(ofCase: identifier.text, on: base) != nil {
                rules.root(expr, holdsParts: holdsParts)
            } else {
                memberPlace(
                    named: identifier.text,
                    at: identifier.location,
                    of: base,
                    in: expr.location,
                    under: rules,
                    holdsParts: holdsParts,
                )
            }

        // An element steps into an element of the place its base names.
        case .element(let base, let index):
            element(at: index, of: base, in: expr.location, under: rules)

        // A bare name roots the place in what it names.
        case .name(.unqualified, let identifier):
            place(named: identifier.text, at: expr.location, under: rules, holdsParts: holdsParts)

        // Anything else is the place's root.
        default:
            rules.root(expr, holdsParts: holdsParts)
        }
    }

    /// Checks a bare name, which the source writes at `range`, as a place under the given rules: a local, or a field
    /// of `self`, which is the same place as `self.name`. Reports a name that names no place, and a place the rules
    /// refuse. The flag says whether the place goes on into a field or an element of it.
    private func place(
        named name: borrowing String,
        at range: borrowing SourceLocation,
        under rules: borrowing some PlaceRules,
        holdsParts: borrowing Bool,
    ) -> TypedPlace? {
        // `_` names no place; it only drops a value, or leaves a parameter unnamed.
        if name == "_" {
            return noPlace(reporting: rules.error(naming: .underscore, copy name), at: range)
        }

        return switch names.lookUp(name, at: range, for: .ordinary) {
        // A local is the place's root.
        case .inScope(.local(let local)):
            localPlace(local, at: range, under: rules, holdsParts: holdsParts)

        // A field of `self` goes on from `self`, so the rules check both, as they would in `self.name`.
        case .instanceField(let selfParameter, let index, let field):
            instanceFieldPlace(index, field, of: selfParameter, at: range, under: rules, holdsParts: holdsParts)

        // A local, a function or a type whose declaration failed was reported there.
        case .inScope(.failed),
            .failed:
            nil

        // A function or a type is no place.
        case .functions, .addressBuiltin:
            noPlace(reporting: rules.error(naming: .function, copy name), at: range)
        case .method(let type):
            noPlace(reporting: rules.error(naming: .method(of: type), copy name), at: range)
        case .type:
            noPlace(reporting: rules.error(naming: .type, copy name), at: range)

        // Nothing has the name.
        case nil:
            noPlace(reporting: .notDeclared(name: copy name), at: range)
        }
    }

    /// The whole of `local`, which the source names at `range`, as a place under the given rules, or nil where they
    /// refuse it. The flag says whether the place goes on into a field or an element of it.
    private func localPlace(
        _ local: borrowing LocalID,
        at range: borrowing SourceLocation,
        under rules: borrowing some PlaceRules,
        holdsParts: borrowing Bool,
    ) -> TypedPlace? {
        guard rules.admits(local, at: range, holdsParts: holdsParts) else {
            return nil
        }
        return (CheckedPlace(root: .local(copy local, range: copy range)), names[local].type)
    }

    /// The field at `index` of the `self` that `selfParameter` holds, which the source names by its bare name at
    /// `range`, as a place under the given rules, or nil where they refuse `self` or the field. The flag says whether
    /// the place goes on into a part of the field.
    private func instanceFieldPlace(
        _ index: borrowing Int,
        _ field: borrowing Field,
        of selfParameter: borrowing LocalID,
        at range: borrowing SourceLocation,
        under rules: borrowing some PlaceRules,
        holdsParts: borrowing Bool,
    ) -> TypedPlace? {
        guard let holder = localPlace(selfParameter, at: range, under: rules, holdsParts: true) else {
            return nil
        }
        guard admits(field, at: range, under: rules, holdsParts: holdsParts) else {
            return nil
        }
        return (holder.place.appending(.field(copy index, range: copy range)), field.type)
    }

    /// Whether a place may go into `field`, whose name the source writes at `nameRange`, under the given rules,
    /// reporting why where it may not. The flag says whether the place goes on into a part of the field. One that goes
    /// on past a pointer that the field holds lies at the pointer's address, outside the field, so the field's rules
    /// don't hold there.
    private func admits(
        _ field: Field,
        at nameRange: SourceLocation,
        under rules: some PlaceRules,
        holdsParts: Bool,
    ) -> Bool {
        if holdsParts, case .pointer = field.type {
            return true
        }
        return rules.admits(field, at: nameRange)
    }

    /// Reports why a bare name names no place, and returns nil in place of the place.
    private func noPlace(reporting error: borrowing ErrorCode, at range: borrowing SourceLocation) -> TypedPlace? {
        errors.report(error, at: range)
        return nil
    }

    /// Checks `base.name`, which the source writes at `range`, as a place under the given rules: the place of a
    /// field, or, where the rules let a place hold it, of a value property's value. The flag says whether the place
    /// goes on into a part of the member.
    private func memberPlace(
        named name: borrowing String,
        at nameRange: borrowing SourceLocation,
        of base: borrowing Expr,
        in range: borrowing SourceLocation,
        under rules: borrowing some PlaceRules,
        holdsParts: borrowing Bool,
    ) -> TypedPlace? {
        switch member(named: name, at: nameRange, of: base, in: copy range, under: rules, holdsParts: holdsParts) {
        case .waiting(let field as BarePlace)?:
            (field.place, field.placeType)
        case .typed(let property)?:
            rules.place(holding: property, at: nameRange)
        // A member that failed was reported, and no other value is a member.
        case .waiting?,
            nil:
            nil
        }
    }

    /// Checks `base.name`, which the source writes at `range`, under the rules of the position it stands in: the
    /// property called `name` of the value its base names, as the value it gives. A field gives the part of the base's
    /// place that holds it, which waits for its position, and a value property, such as an array's count, the value
    /// it computes. Reports a name that names no property of the base's type. The flag says whether the place goes on
    /// into a part of the member.
    private func member(
        named name: borrowing String,
        at nameRange: borrowing SourceLocation,
        of base: borrowing Expr,
        in range: consuming SourceLocation,
        under rules: borrowing some PlaceRules,
        holdsParts: borrowing Bool,
    ) -> CheckedValue? {
        // A base that failed was reported.
        guard let holder = place(base, under: rules, holdsParts: true) else {
            return nil
        }

        switch module.declarations.instanceMember(named: name, of: holder.type, for: .ordinary) {
        // A field is the part of its base's place that holds it, where the rules admit it here; one they don't was
        // reported.
        case .field(let index, let field)?:
            guard admits(field, at: nameRange, under: rules, holdsParts: holdsParts) else {
                return nil
            }
            let place = holder.place.appending(.field(copy index, range: copy range))
            return .waiting(BarePlace(place: place, placeType: field.type, range: range))

        // An array's count is a UInt that the array's type fixes.
        case .count(let count)?:
            return .typed(CheckedExpr(kind: .arrayCount(holder.place, count: count), type: .uint, range: range))

        // A pointer's `pointee` is the place at the address the pointer holds, which waits for its position as a
        // field does. The compiler can't check that the address holds a value, so only `unsafe` code reaches it, and
        // only where the pointee takes memory.
        case .pointee(let pointee)?:
            requireUnsafe(for: name, at: nameRange)
            guard takesMemory(pointee, for: name, at: nameRange) else {
                return nil
            }
            return pointeePlace(at: holder, in: copy range).map {
                .waiting(BarePlace(place: $0, placeType: pointee, range: range))
            }

        // A method is called, never named as a value or a place.
        case .pointerMethod?:
            errors.report(rules.error(naming: .function, copy name), at: nameRange)
            return nil
        case .methods?:
            errors.report(rules.error(naming: .method(of: typeName(of: holder.type)), copy name), at: nameRange)
            return nil

        // A declaration that failed might have been the member's, and was reported there.
        case .failed?:
            errors.taints.taint()
            return nil

        // The type has no member of the name.
        case nil:
            reportNoProperty(named: name, at: nameRange, of: holder.type)
            return nil
        }
    }

    /// The place at the address that the pointer at `pointer` holds, which the source names at `range`.
    private func pointeePlace(at pointer: consuming TypedPlace, in range: consuming SourceLocation) -> CheckedPlace? {
        pointerValue(at: pointer).map { CheckedPlace(root: .pointee(of: $0, range: range)) }
    }

    /// The value of the pointer at `pointer`, read as an operand. A pointer is implicitly copyable, so the read reports
    /// nothing.
    private func pointerValue(at pointer: consuming TypedPlace) -> CheckedExpr? {
        given(BarePlace(place: pointer.place, placeType: pointer.type, range: pointer.place.range), to: .operand)
    }

    /// Checks `base[indexExpr]`, the element at a UInt index of the array or the pointer its base names, which the
    /// source writes at `range`. Reports a base that is neither, and an index that isn't a UInt.
    private func element(
        at indexExpr: borrowing Expr,
        of base: borrowing Expr,
        in range: consuming SourceLocation,
        under rules: borrowing some PlaceRules,
    ) -> TypedPlace? {
        // The base and the index are both checked, so each one's errors are reported; a literal index is a UInt.
        let holder = place(base, under: rules, holdsParts: true)
        let indexExpected = Expectation(.uint, at: .operand) { _, found in .indexNotUInt(found: found) }
        let index = check(indexExpr, expecting: indexExpected)
        guard let holder else {
            return nil
        }

        // The base's type says how its elements lie.
        switch holder.type {
        case .array(let count, let element):
            return index.map { arrayElement(at: $0, of: holder.place, count: count, element, in: range) }
        case .pointer(let pointee):
            return pointerElement(at: index, of: holder, pointingTo: pointee, in: range)
        // Only an array and a pointer have elements.
        case .scalar, .void, .named:
            errors.report(.notIndexable(found: typeName(of: holder.type)), at: base.location)
            return nil
        }
    }

    /// The element at `index` of the array of `count` values of `element` at `array`, which the source writes at
    /// `range`. Reports an integer literal index past the array's end.
    private func arrayElement(
        at index: consuming CheckedExpr,
        of array: consuming CheckedPlace,
        count: borrowing Int,
        _ element: borrowing RayoType,
        in range: borrowing SourceLocation,
    ) -> TypedPlace {
        // An integer literal is known as the program is checked, so one past the array's end is an error here; any
        // other index is checked as the program runs. The element still has a meaning, the trap that index would
        // reach as the program runs, so the error leaves the body's meaning whole.
        if case .integerLiteral(let value, _) = index.kind, value >= count {
            let array = typeName(of: .array(count: copy count, element: copy element))
            errors.reportKeepingMeaning(.indexOutOfRange(index: UInt64(value), type: array), at: index.range)
        }
        return (array.appending(.element(index: index, count: copy count, range: copy range)), copy element)
    }

    /// The element at `index` of the pointer at `pointer`, to a value of `pointee`, which the source writes at
    /// `range`: the place `index` values of `pointee` further on, `p.advanced(by: Int(i)).pointee`. Only `unsafe` code
    /// reaches it, as it does the pointee. Reports a pointee that takes no memory, whose elements would all lie at one
    /// address.
    private func pointerElement(
        at index: consuming CheckedExpr?,
        of pointer: consuming TypedPlace,
        pointingTo pointee: borrowing RayoType,
        in range: borrowing SourceLocation,
    ) -> TypedPlace? {
        // Report an element outside `unsafe`, or of a pointee that takes no memory.
        let operation = module.diagnosticText(at: range)
        requireUnsafe(for: operation, at: range)
        guard takesMemory(pointee, for: operation, at: range), let index, let start = pointerValue(at: pointer) else {
            return nil
        }

        // The index converts to an Int, which panics where it doesn't fit and overflow checks are on.
        let types = module.declarations.types
        let toInt = Signature(of: .conversion(from: .uint, to: .int))
        let conversion = toInt.target.call(passing: [index], to: toInt.parameters, returning: .int, among: types)
        let offset = CheckedExpr(kind: conversion, type: .int, range: index.range)

        // The element lies where the pointer advanced by the index points.
        let advanced = Signature(of: .advanced(of: copy pointee), calledOn: start)
        let call = advanced.target.call(
            passing: [offset],
            to: advanced.parameters,
            returning: .pointer(copy pointee),
            among: types,
        )
        let address = CheckedExpr(kind: call, type: .pointer(copy pointee), range: copy range)
        return (CheckedPlace(root: .pointee(of: address, range: copy range)), copy pointee)
    }

    /// Reports that a value of `type` has no property called `name`, which the source writes at `nameRange`.
    private func reportNoProperty(
        named name: borrowing String,
        at nameRange: borrowing SourceLocation,
        of type: borrowing RayoType,
    ) {
        let code: ErrorCode = switch type {
        // An array has its count besides fields, and a pointer its pointee and its methods, so the error names the
        // property a member.
        case .array, .pointer:
            .noSuchMember(type: typeName(of: type), name: copy name)
        // Any other type's properties are fields alone.
        case .scalar, .void, .named:
            .noSuchField(type: typeName(of: type), field: copy name)
        }
        errors.report(code, at: nameRange)
    }

    /// Checks `left op right`, where the source `spelled` the operator as written, such as `+=` for a
    /// compound assignment's `+`.
    func binary(
        _ op: consuming CheckedBinaryOperator,
        _ left: consuming CheckedExpr,
        _ right: consuming CheckedExpr,
        spelled: borrowing String,
        in range: consuming SourceLocation,
    ) -> CheckedExpr? {
        // Integers of two widths meet at the wider: the narrower one widens to the other's type where it can.
        let left = TypeFit.fitted(left, to: right.type) ?? copy left
        let right = TypeFit.fitted(right, to: left.type) ?? copy right

        // Operands the operator doesn't take were reported.
        guard let result = resultType(of: op, left, right, spelled: spelled, in: range) else {
            return nil
        }
        return CheckedExpr(kind: .binary(op, left, right), type: result, range: range)
    }

    /// Checks `left op right` for `&&` or `||`, which the source `spelled` as written, and which take two Bools and
    /// give a Bool.
    private func shortCircuit(
        _ op: consuming ShortCircuitOperator,
        _ left: consuming CheckedExpr,
        _ right: consuming CheckedExpr,
        spelled: borrowing String,
        in range: consuming SourceLocation,
    ) -> CheckedExpr? {
        // Operands of any other type were reported.
        guard operands(of: spelled, left, right, are: .bool, in: range) else {
            return nil
        }
        return CheckedExpr(kind: .shortCircuit(op, left, right), type: .bool, range: range)
    }

    /// The type `left op right` gives, or nil after reporting operands that `op`, which the source `spelled` as
    /// written, doesn't take.
    private func resultType(
        of op: borrowing CheckedBinaryOperator,
        _ left: borrowing CheckedExpr,
        _ right: borrowing CheckedExpr,
        spelled: borrowing String,
        in range: borrowing SourceLocation,
    ) -> RayoType? {
        switch op {
        // Arithmetic takes two integers of one type, and gives a value of that type.
        case .arithmetic:
            integerOperands(of: spelled, left, right, in: range) ? left.type : nil

        // An ordering takes two integers of one type, and gives a Bool.
        case .comparison(.less),
            .comparison(.lessEqual),
            .comparison(.greater),
            .comparison(.greaterEqual):
            integerOperands(of: spelled, left, right, in: range) ? .bool : nil

        // `==` and `!=` take two values of one type that compares, and give a Bool.
        case .comparison(.equal),
            .comparison(.notEqual):
            comparable(spelled, left, right, in: range) ? .bool : nil
        }
    }

    /// Whether `==` or `!=`, as the source `spelled` it, compares `left` with `right`, reporting it when it doesn't.
    private func comparable(
        _ spelled: String,
        _ left: CheckedExpr,
        _ right: CheckedExpr,
        in range: SourceLocation,
    ) -> Bool {
        // Comparing values of two types is reported.
        guard left.type == right.type else {
            let code = ErrorCode.operandsDiffer(
                op: spelled,
                left: typeName(of: left.type),
                right: typeName(of: right.type),
            )
            errors.report(code, at: range)
            return false
        }

        // Comparing values of a type that doesn't compare is reported.
        guard isEquatable(left.type) else {
            errors.report(.incomparable(op: spelled, type: typeName(of: left.type)), at: range)
            return false
        }
        return true
    }

    /// Whether `==` and `!=` compare values of `type`.
    private func isEquatable(_ type: RayoType) -> Bool {
        switch type {
        // Every scalar compares: an integer or a Bool. So does a pointer, by its address.
        case .scalar, .pointer:
            true
        // A Void value holds nothing to compare, and a struct and an array have no `==`.
        case .void, .named, .array:
            false
        }
    }

    /// Whether `left` and `right` are integers of one type, reporting it when they aren't.
    private func integerOperands(
        of spelled: String,
        _ left: CheckedExpr,
        _ right: CheckedExpr,
        in range: SourceLocation,
    ) -> Bool {
        // Two integers of one type pass.
        if left.type == right.type && left.type.isInteger {
            return true
        }

        // Two integers of types neither of which widens to the other are reported as such.
        let (leftName, rightName) = (typeName(of: left.type), typeName(of: right.type))
        let code: ErrorCode = if left.type.isInteger && right.type.isInteger {
            .operandsDiffer(op: spelled, left: leftName, right: rightName)
        } else {
            .integerOperands(op: spelled, left: leftName, right: rightName)
        }
        errors.report(code, at: range)
        return false
    }

    /// Whether `left` and `right` both have `type`, reporting it when they don't.
    private func operands(
        of spelled: String,
        _ left: CheckedExpr,
        _ right: CheckedExpr,
        are type: RayoType,
        in range: SourceLocation,
    ) -> Bool {
        // Two operands of the type pass.
        if TypeFit.fits(left.type, type) && TypeFit.fits(right.type, type) {
            return true
        }
        let code = ErrorCode.operandTypes(
            op: spelled,
            needs: typeName(of: type),
            left: typeName(of: left.type),
            right: typeName(of: right.type),
        )
        errors.report(code, at: range)
        return false
    }
}

/// The rules of a place that an expression reads, which may start from any value, step into any field, and go on
/// from any value property, whose value it holds as a call's result.
extension ExpressionChecker: PlaceRules {
    func root(_ expr: Expr, holdsParts: Bool) -> TypedPlace? {
        // A value roots the place in a temporary that holds the value, which is only read from. A `copy` of a place
        // is a value like any other, so a part taken from it moves out of the copy and leaves the place whole. A value
        // that failed was reported.
        guard let value = check(expr, at: .operand) else {
            return nil
        }
        return temporary(holding: value)
    }

    func admits(_ local: LocalID, at range: SourceLocation, holdsParts: Bool) -> Bool {
        true
    }

    func error(naming nonPlace: consuming NonPlaceName, _ name: consuming String) -> ErrorCode {
        switch nonPlace {
        // `_` names no value; it only drops one, or leaves a parameter unnamed.
        case .underscore:
            .underscoreValue
        case .function:
            .functionAsValue(name: name)
        case .method(let type):
            .methodAsValue(name: name, type: type)
        case .type:
            .typeAsValue(name: name)
        }
    }

    func admits(_ field: Field, at nameRange: SourceLocation) -> Bool {
        true
    }

    func place(holding property: CheckedExpr, at nameRange: SourceLocation) -> TypedPlace? {
        (CheckedPlace(root: .temporary(property)), property.type)
    }
}
