import RayoCheckedModule
import RayoDiagnostics
import RayoSource
import RayoSyntax

/// Checks expressions: the names they use, their operators' operands, and the types they give.
struct ExpressionChecker {
    /// Checks the bodies of the module's functions, where a call needs the result type that one gives.
    let functions: FunctionChecker
    /// Where the check reports what it finds in the body.
    let errors: BodyErrors
    let names: NameScopes
    /// Where a run of the body being checked can go.
    let reachability: Reachability
    /// Where a `return`, a `break` and a `continue` in the code being checked leave for.
    let jumps: JumpTargets
    /// The operations in the body that only `unsafe` code may run, as far as it has been checked.
    let unsafeOperations: UnsafeOperations
    /// The innermost `unsafe` around the code being checked, which an operation the compiler can't check needs, or nil
    /// where the code lies in none.
    let enclosingUnsafe: SourceLocation?

    /// The module that declares the function whose body is being checked.
    var module: DeclaredModule {
        borrow { functions.module }
    }

    /// A checker of the expressions in the body of a loop that the code being checked holds.
    var insideLoop: ExpressionChecker {
        ExpressionChecker(
            functions: functions,
            errors: errors,
            names: names,
            reachability: reachability,
            jumps: jumps.insideLoop,
            unsafeOperations: unsafeOperations,
            enclosingUnsafe: enclosingUnsafe,
        )
    }

    /// A checker of the expressions inside the `unsafe` block, or after the `unsafe`, that the code being checked holds
    /// at `range`.
    func insideUnsafe(at range: consuming SourceLocation) -> ExpressionChecker {
        ExpressionChecker(
            functions: functions,
            errors: errors,
            names: names,
            reachability: reachability,
            jumps: jumps,
            unsafeOperations: unsafeOperations,
            enclosingUnsafe: range,
        )
    }

    /// Notes `operation`, which the source writes at `range` and which only `unsafe` code may run, and reports it where
    /// it lies in no `unsafe`. The code keeps its meaning, so the stages after checking still report what they find in
    /// it.
    func requireUnsafe(for operation: String, at range: SourceLocation) {
        unsafeOperations.note(at: range, in: enclosingUnsafe)
        if enclosingUnsafe == nil {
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

    /// Checks `expr` on its own, leaving it to wait for its position where it is a number literal, an operator on
    /// operands that wait, an array literal, an implicit member, a place written bare, an `if`, a `&` or a `mutable`.
    func value(of expr: borrowing Expr) -> CheckedValue? {
        // Check the inner operation while keeping the entire expression's location for diagnostics.
        switch expr.unparenthesized.kind {
        case .parenthesized:
            preconditionFailure("unparenthesized expressions cannot start with a grouping node")

        // The surrounding expression determines which number type must hold the literal.
        case .intLiteral(let magnitude):
            .waiting(.numberLiteral(.integer(magnitude: magnitude, isNegative: false, range: expr.location)))
        case .floatLiteral(let digits):
            .waiting(.numberLiteral(.float(digits: digits, isNegative: false, range: expr.location)))

        // `-` waits for a type where its operand does, and `!` is a Bool.
        case .unary(let op, let operand):
            unary(op, operand, in: expr.location)

        // A binary operator waits for a type where it is arithmetic and both its operands do.
        case .binary(let op, let left, let right):
            binary(op, left, right, in: expr.location)

        // A range is no value yet, only what a loop goes over.
        case .range(_, let lower, let upper):
            unsupportedRange(from: lower, to: upper, in: expr.location)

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
            CallChecker(expressions: self).call(callee, arguments, in: expr.location).map { called($0) }

        // A `copy` copies the value of the place it names, and covers the whole `copy place`.
        case .copy(let copied):
            place(copied, as: .value).flatMap {
                canCopy($0.type, at: expr.location)
                    ? .typed(CheckedExpr(kind: .copy($0.place), type: $0.type, range: expr.location))
                    : nil
            }

        // A `consume` moves the value out of the place it names, and covers the whole `consume place`.
        case .consume(let consumed):
            place(consumed, as: .value).flatMap { consume($0, in: expr.location) }.map { .typed($0) }

        // A `&` lends the place it names, and waits for its position to say whether it takes the place lent.
        case .reference(let lent):
            place(lent, as: .value).map {
                .waiting(.lentPlace(LentPlace(place: $0.place, placeType: $0.type, range: expr.location)))
            }

        // So does a `mutable`, which lends the place for change.
        case .mutableReference(let lent):
            mutablyLentValue(of: lent, in: expr.location, by: .lend)

        // An `if` read for its value gives the value of the branch that runs, so its branches' values wait for its
        // position as the `if` does.
        case .if(let ifExpr):
            BranchChecker(expressions: self).value(of: ifExpr, in: expr.location).map { .waiting(.branched($0)) }
        case .when(let match):
            WhenChecker(expressions: self, range: expr.location).value(of: match)

        // `unsafe` before an expression is an `unsafe` block around it, which runs no statements.
        case .unsafe(let operand):
            unsafeValue(of: operand, in: expr.location) { $0.value(of: $1) }

        // An `unsafe` block used for its value gives the value of the expression it ends in.
        case .unsafeBlock(let unsafeBlock):
            UnsafeBlockChecker(expressions: self).value(of: unsafeBlock.block, in: expr.location) {
                $0.value(of: $1)
            }

        // An array literal waits for its position to give it a type, which its elements settle to.
        case .arrayLiteral(let elements):
            arrayLiteral(of: elements, in: expr.location)
        }
    }

    /// `value`, which a call gives. One of a function that only destroys a place waits for its position, which may use
    /// the result that the function doesn't return.
    private func called(_ value: consuming CheckedValue) -> CheckedValue {
        guard case .typed(let call) = copy value, case .call(.function(let id), _) = call.kind,
              let place = module.placeDestroyed(by: id) else {
            return value
        }
        return .waiting(.missingResult(MissingResult(
            call: call,
            function: module[id].signature.ownName,
            place: place,
        )))
    }

    /// Checks `expression`, an operand of an operator, on its own. The operator uses its value, so an operand that ends
    /// in a missing result is reported here, and the other operand isn't checked against it.
    private func operandValue(of expression: borrowing Expr) -> CheckedValue? {
        // An operand that failed was reported, and one that ends in a missing result fails here.
        guard let value = value(of: expression), !reportMissingResults(among: [value]) else {
            return nil
        }
        return value
    }

    /// Reports the missing results that any of `values` ends in, and returns whether there are any. The values take
    /// their type from each other, so the missing result may have given it to the rest, which report only the errors
    /// they have without one.
    func reportMissingResults(among values: borrowing [CheckedValue]) -> Bool {
        // Leave values that all give their results to the caller.
        guard values.contains(where: \.endsInMissingResult) else {
            return false
        }

        // A value that ends in a missing result reports it as it settles.
        for value in copy values {
            if value.endsInMissingResult {
                _ = settled(value, toward: nil, at: .operand)
            } else {
                reportSettlingErrors(of: [value])
            }
        }
        return true
    }

    /// Checks `expression`, which names a place, and leaves the place to wait for its position.
    private func barePlaceValue(of expression: consuming Expr) -> CheckedValue? {
        // The value covers the whole expression, parentheses included. A place that failed was reported.
        let location = expression.location
        return place(consume expression, as: .value).map {
            .waiting(.barePlace(BarePlace(place: $0.place, placeType: $0.type, range: location)))
        }
    }

    private func implicitMember(
        _ identifier: borrowing Identifier,
        in location: consuming SourceLocation
    ) -> CheckedValue {
        let reference = ImplicitMember(name: identifier.text, nameRange: location, arguments: nil, range: location)
        return .waiting(.implicitMember(consume reference))
    }

    /// A qualified name can select an enum case or access a property on a value.
    private func qualifiedMember(
        _ identifier: borrowing Identifier,
        of base: consuming Expr,
        in location: consuming SourceLocation,
    ) -> CheckedValue? {
        // A case, or a member that failed, settles toward the type that the base names.
        if let type = type(ofCase: identifier.text, on: base) {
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
            in: copy location,
            as: .value,
        )?.value(in: location)
    }

    /// Checks `expr` on its own as the argument of `ptr(to:)`, as `value(of:)` does any other, but for a `mutable` of a
    /// temporary, bare or inside `unsafe`, which is refused as an address that would outlive the temporary.
    func addressedValue(of expr: borrowing Expr) -> CheckedValue? {
        switch expr.unparenthesized.kind {
        case .mutableReference(let lent):
            mutablyLentValue(of: lent, in: expr.location, by: .address)
        // `unsafe`, and an `unsafe` block's last expression, give on the place a `mutable` in them lends, so that
        // place is lent for its address all the same.
        case .unsafe(let operand):
            unsafeValue(of: operand, in: expr.location) { $0.addressedValue(of: $1) }
        case .unsafeBlock(let unsafeBlock):
            UnsafeBlockChecker(expressions: self).value(of: unsafeBlock.block, in: expr.location) {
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
        check(insideUnsafe(at: range), operand).map {
            .waiting(.block(BlockValue(statements: [], value: $0, range: range)))
        }
    }

    /// `mutable lent`, written at `range`, waiting for its position. A `&` as `lent` is reported, since the reference
    /// it makes is a temporary, and so is a place that code may not change as `change` says, wherever the `mutable`
    /// stands.
    private func mutablyLentValue(
        of lent: borrowing Expr,
        in range: consuming SourceLocation,
        by change: borrowing PlaceChange,
    ) -> CheckedValue? {
        switch lent.unparenthesized.kind {
        case .reference(let operand):
            mutableOfReference(operand, referenceRange: lent.location, in: range)
        default:
            changedPlace(lent, by: change).map {
                .waiting(.mutablyLentPlace(MutablyLentPlace(place: $0.place, placeType: $0.type, range: range)))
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
        guard let lentPlace = place(operand, as: .value) else {
            return nil
        }

        // A reference to a temporary isn't supported at all.
        guard !lentPlace.place.liesInTemporary else {
            errors.report(.unsupportedLentValue, at: copy referenceRange)
            return nil
        }

        // Any other says to lend the place itself.
        let placeName = module.diagnosticText(at: lentPlace.place.range)
        errors.report(.mutableOfReference(place: placeName), at: copy range)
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
    /// own error where it has one for the value, else the conversion to write for a number, else a plain mismatch. A
    /// place gets no conversion to write, since the position takes the place itself.
    func reportMismatch(of type: RayoType, at range: SourceLocation, _ expected: Expectation, isPlace: Bool) {
        // Name both types, and see whether a conversion between them could be written.
        let (expectedName, found) = (typeName(of: expected.type), typeName(of: type))
        let isConvertible = !isPlace && type.isNumber && expected.type.isNumber

        // Report the position's own error, the conversion or the plain mismatch.
        let code: ErrorCode = switch (expected.mismatch, isConvertible) {
        case (.always(let report)?, _),
            (.unlessConvertible(let report)?, false):
            report(expectedName, found)
        case (_, true):
            .numberDoesntWiden(found: found, expected: expectedName)
        case (nil, false):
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

        // No element holds a Void value, whatever type the literal's position asks for.
        if let index = checked.firstIndex(where: \.isVoid) {
            errors.report(.voidElement(type: typeName(of: .void)), at: elements[index].location)
            reportSettlingErrors(of: values)
            return nil
        }

        // The literal waits for its position to give it a type.
        return capped(ArrayLiteral(elements: checked, range: range)).map { .waiting(.arrayLiteral($0)) }
    }

    /// `literal`, where no type it settles to nests past the limit. One past the limit is reported, with its elements'
    /// own errors, and fails, so the literals around it fail unreported.
    private func capped(_ literal: ArrayLiteral) -> ArrayLiteral? {
        let limit = NestingKind.type.maximumDepth
        guard literal.typeLevels <= limit else {
            errors.report(.nestingTooDeep(limit: limit), at: literal.range)
            reportSettlingErrors(of: literal.elements)
            return nil
        }
        return literal
    }

    /// Checks `op operandExpr`, which waits for a type where `op` is `-` and its operand does.
    private func unary(_ op: UnaryOperator, _ operandExpr: Expr, in range: SourceLocation) -> CheckedValue? {
        switch op {
        case .negate:
            negation(of: operandExpr, in: range)
        case .not:
            not(operandExpr, in: range)
        }
    }

    /// Negates number literals before choosing their type, so the least value of a signed integer type fits.
    private func negation(of operandExpr: consuming Expr, in range: consuming SourceLocation) -> CheckedValue? {
        guard let operand = operandValue(of: operandExpr) else {
            return nil
        }

        // A number literal's sign is part of its value.
        if case .waiting(.numberLiteral(let literal)) = operand {
            return .waiting(.numberLiteral(literal.negated(at: range)))
        }

        // Any other operand that waits for a type leaves the negation to wait for it too.
        if operand.type == nil {
            return .waiting(.operation(WaitingOperation(.negate(operand), range: range, in: module.declarations)))
        }

        // An operand of a type of its own gives the negation that type. One that failed was reported.
        return settled(operand, toward: nil, at: .operand).flatMap { settled in
            negation(of: settled, in: range).map { .typed($0) }
        }
    }

    /// Negates `operand`, over `range`, which keeps its type, reporting an operand whose type has no sign.
    func negation(of operand: consuming CheckedExpr, in range: consuming SourceLocation) -> CheckedExpr? {
        let type = operand.type
        guard isNegatable(type, in: range) else {
            return nil
        }
        return CheckedExpr(kind: .unary(.negate, operand), type: type, range: range)
    }

    /// Whether `type` has `-`, reporting a negation at `range` where it doesn't.
    func isNegatable(_ type: borrowing RayoType, in range: borrowing SourceLocation) -> Bool {
        // Negating an unsigned value overflows for every value but 0, so only a signed type has `-`.
        guard type.isSigned else {
            errors.report(
                .signedOperand(op: UnaryOperator.negate.rawValue, found: typeName(of: copy type)),
                at: copy range,
            )
            return false
        }
        return true
    }

    /// Checks `!operandExpr`, which takes a Bool, a type no untyped value fits.
    private func not(_ operandExpr: Expr, in range: SourceLocation) -> CheckedValue? {
        let operand = check(operandExpr, expecting: Expectation(.bool, at: .operand))
        return operand.map { .typed(CheckedExpr(kind: .unary(.not, $0), type: .bool, range: range)) }
    }

    /// Checks `leftExpr op rightExpr`, which waits for a type where it is arithmetic on two operands that do.
    private func binary(
        _ op: borrowing BinaryOperator,
        _ leftExpr: borrowing Expr,
        _ rightExpr: borrowing Expr,
        in range: consuming SourceLocation,
    ) -> CheckedValue? {
        // Both operands are checked, so each one's errors are reported, before the operator is.
        let left = operandValue(of: leftExpr)
        let right = operandValue(of: rightExpr)

        // An operand that failed was reported already, and the other one's literals are settled for their own errors.
        guard let left, let right else {
            reportSettlingErrors(of: [left, right])
            return nil
        }

        // Arithmetic on two operands that wait for a type gives a value of their type, so it waits for one too.
        let operation = BinaryOperation(copy op)
        if case .computed(.arithmetic(let arithmetic)) = operation,
           left.type == nil,
           right.type == nil {
            let op = WaitingOperation.Operator.arithmetic(arithmetic, left, right)
            return .waiting(.operation(WaitingOperation(op, range: range, in: module.declarations)))
        }

        // Any other operator takes operands of settled types. Two that it computes on share one default type.
        let shared: RayoType? = if case .computed = operation {
            CheckedValue.sharedDefault(of: [left, right], in: module.declarations)
        } else {
            nil
        }

        // An operand that failed was reported.
        guard let (settledLeft, settledRight) = settledOperands(left, right, sharing: shared) else {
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

    /// Settles `left` and `right`, the operands of one operator, beside each other. One that waits for a type takes
    /// that of the other, or its default type where it can't settle to that type. Two that wait take `shared`, or each
    /// its default type where that is nil. Returns nil where one failed, which was reported.
    func settledOperands(
        _ left: borrowing CheckedValue,
        _ right: borrowing CheckedValue,
        sharing shared: borrowing RayoType? = nil,
    ) -> (left: CheckedExpr, right: CheckedExpr)? {
        // Both settle, so each one's errors are reported.
        let settledLeft = settled(copy left, toward: right.type ?? copy shared, at: .operand)
        let settledRight = settled(copy right, toward: left.type ?? copy shared, at: .operand)
        guard let settledLeft, let settledRight else {
            return nil
        }
        return (settledLeft, settledRight)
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
        // Two values of an enum may compare by their tags alone.
        let type = left.type
        if op == .comparison(.equal) || op == .comparison(.notEqual), type == right.type,
           let enumeration = module.declarations.types.enumeration(type) {
            // They do where the enum has no payload to compare, or where one is written as a case without one.
            let leftCase = emptyCase(namedBy: leftExpr, of: type)
            let rightCase = emptyCase(namedBy: rightExpr, of: type)
            if !enumeration.hasPayload || leftCase != nil || rightCase != nil {
                guard let leftTag = tag(of: left, writtenAs: leftCase, enumeration),
                      let rightTag = tag(of: right, writtenAs: rightCase, enumeration)
                else {
                    return nil
                }
                return CheckedExpr(kind: .binary(op, leftTag, rightTag), type: .bool, range: range)
            }
        }

        // Any other operands must be of the types that the operator takes.
        return binary(op, left, right, spelled: spelled, in: range)
    }

    /// The index of the case of the enum `type` that `expression` names, or nil where it names none or one with a
    /// payload.
    private func emptyCase(namedBy expression: borrowing Expr, of type: borrowing RayoType) -> Int? {
        // Only a name can be a case's.
        guard case .name(let qualification, let identifier) = expression.unparenthesized.kind else {
            return nil
        }

        // A case can use the expected type or name its type explicitly.
        switch qualification {
        case .unqualified:
            return nil
        case .implicit:
            break
        case .explicit(let base):
            guard names.type(namedBy: base) != nil else {
                return nil
            }
        }

        // Find the member that the enum has of the name.
        guard case .statics(let statics)? = module.declarations.typeMember(named: identifier.text, of: copy type),
              let member = statics.enumCase,
              member.isEmpty
        else {
            return nil
        }
        return member.index
    }

    /// The tag of `value`, an enum of `type` that the source may name as the case at `index`, or nil after reporting a
    /// value too large for the stack.
    private func tag(
        of value: consuming CheckedExpr,
        writtenAs index: borrowing Int?,
        _ type: borrowing EnumType,
    ) -> CheckedExpr? {
        // A case that the source names tells its tag, so the program makes no value that it would have to destroy.
        if let index = copy index {
            let known = CheckedExprKind.integerLiteral(Int128(index), type.tag)
            return CheckedExpr(kind: known, type: .scalar(type.tag), range: value.range)
        }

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

    /// Checks an expression that names a place, such as `e.stats.hp` or `e.party[i]`, for a position that names it as
    /// `role`: first where the place starts, then each field or element it goes into. Returns nil once it has reported
    /// a mistake in any of them. Whether code may change the place is for `refusal(of:to:)` to say.
    func place(_ expr: borrowing Expr, as role: borrowing PlaceRole) -> TypedPlace? {
        switch expr.unparenthesized.kind {
        // A member names a field of the place its base names, or a value property, whose value a temporary holds.
        case .name(.explicit(let base), let identifier):
            if type(ofCase: identifier.text, on: base) != nil {
                root(expr)
            } else {
                memberPlace(
                    named: identifier.text,
                    at: identifier.location,
                    of: base,
                    in: expr.location,
                    as: role,
                )
            }

        // An element steps into an element of the place its base names.
        case .element(let base, let index):
            element(at: index, of: base, in: expr.location, as: role)

        // A bare name roots the place in what it names.
        case .name(.unqualified, let identifier):
            place(named: identifier.text, at: expr.location, as: role)

        // Anything else is the place's root.
        default:
            root(expr)
        }
    }

    /// Checks an expression that names no place, such as the call in `make().hp`, as the root of one: the temporary
    /// that holds its value. A `copy` of a place is a value like any other, so a part taken from it moves out of the
    /// copy and leaves the place whole.
    private func root(_ expr: borrowing Expr) -> TypedPlace? {
        // A value that failed was reported.
        guard let value = check(expr, at: .operand) else {
            return nil
        }

        // An `unsafe` around a part of a value that a call or a branch gives leaves the part where it lies.
        if case .place(let place, .lend) = value.kind, place.liesInTemporary {
            return (place, value.type)
        }
        return temporary(holding: value)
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

    /// The type that `base` names, where `name` is one of its cases, or the name of a member of it that failed, which
    /// may have been one. A qualified case such as `State.idle` produces a value even when it starts a longer
    /// expression.
    private func type(ofCase name: borrowing String, on base: borrowing Expr) -> RayoType? {
        // Only a type has cases.
        guard let type = names.type(namedBy: base) else {
            return nil
        }

        // Find what the type has of the name.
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

    /// Checks a bare name, which the source writes at `range`, as a place: a local, or a field of `self`, which is the
    /// same place as `self.name`. Reports a name that names no place, in the words for a position that names one as
    /// `role`.
    private func place(
        named name: borrowing String,
        at range: borrowing SourceLocation,
        as role: borrowing PlaceRole,
    ) -> TypedPlace? {
        // `_` names no place; it only drops a value, or leaves a parameter unnamed.
        if name == "_" {
            return noPlace(reporting: NonPlaceName.underscore.error(naming: copy name, as: role), at: range)
        }

        return switch names.lookUp(name, at: range, for: .ordinary) {
        // A local is the place's root.
        case .inScope(.local(let local)):
            localPlace(local, at: copy range)

        // A field of `self` goes on from `self`. The name covers both.
        case .instanceField(let selfParameter, let index, let field):
            fieldPlace(
                index,
                field,
                of: localPlace(selfParameter, at: copy range).place,
                at: copy range,
                in: copy range,
            )

        // A local, a function or a type whose declaration failed was reported there.
        case .inScope(.failed),
            .failed:
            nil

        // A function or a type is no place.
        case .functions, .addressBuiltin:
            noPlace(reporting: NonPlaceName.function.error(naming: copy name, as: role), at: range)
        case .method(let type):
            noPlace(reporting: NonPlaceName.method(of: type).error(naming: copy name, as: role), at: range)
        case .type:
            noPlace(reporting: NonPlaceName.type.error(naming: copy name, as: role), at: range)

        // Nothing has the name.
        case nil:
            noPlace(reporting: .notDeclared(name: copy name), at: range)
        }
    }

    /// The whole of `local`, which the source names at `range`, as a place.
    private func localPlace(_ local: borrowing LocalID, at range: consuming SourceLocation) -> TypedPlace {
        (CheckedPlace(root: .local(copy local, range: range)), names[local].type)
    }

    /// The part of `holder` that holds `field`, the one at `index` of its struct. The source writes the field's name at
    /// `nameRange`, and names the part at `range`.
    private func fieldPlace(
        _ index: consuming Int,
        _ field: consuming Field,
        of holder: consuming CheckedPlace,
        at nameRange: consuming SourceLocation,
        in range: consuming SourceLocation,
    ) -> TypedPlace {
        let type = field.type
        return (holder.appending(.field(index, field, nameRange: nameRange, range: range)), type)
    }

    /// Reports why a bare name names no place, and returns nil in place of the place.
    private func noPlace(reporting error: consuming ErrorCode, at range: borrowing SourceLocation) -> TypedPlace? {
        errors.report(error, at: copy range)
        return nil
    }

    /// Checks `base.name`, which the source writes at `range`, as a place: the place of a field, or the temporary that
    /// holds a value property's value, as a call's result.
    private func memberPlace(
        named name: borrowing String,
        at nameRange: borrowing SourceLocation,
        of base: borrowing Expr,
        in range: borrowing SourceLocation,
        as role: borrowing PlaceRole,
    ) -> TypedPlace? {
        switch member(named: name, at: nameRange, of: base, in: copy range, as: role) {
        case .place(let place)?:
            place
        case .computed(let property)?:
            (CheckedPlace(root: .temporary(property)), property.type)

        // A member that failed was reported.
        case nil:
            nil
        }
    }

    /// Checks `base.name`, which the source writes at `range`: the property called `name` of the value its base names,
    /// as what it gives. A field gives the part of the base's place that holds it, and a value property, such as an
    /// array's count, the value it computes. Reports a name that names no property of the base's type, and one that
    /// names no place in the words for a position that names one as `role`.
    private func member(
        named name: borrowing String,
        at nameRange: borrowing SourceLocation,
        of base: borrowing Expr,
        in range: consuming SourceLocation,
        as role: borrowing PlaceRole,
    ) -> InstanceProperty? {
        // A base that failed was reported.
        guard let holder = place(base, as: role) else {
            return nil
        }

        switch module.declarations.instanceMember(named: name, of: holder.type, for: .ordinary) {
        // A field is the part of its base's place that holds it.
        case .field(let index, let field)?:
            return .place(fieldPlace(index, field, of: holder.place, at: copy nameRange, in: range))

        // An array's count is a UInt that the array's type fixes.
        case .count(let count)?:
            let kind = CheckedExprKind.arrayCount(holder.place, count: count, nameRange: copy nameRange)
            return .computed(CheckedExpr(kind: kind, type: .uint, range: range))

        // A pointer's `pointee` is the place at the address the pointer holds. The compiler can't check that the
        // address holds a value, so only `unsafe` code reaches it, and only where the pointee takes memory.
        case .pointee(let pointee)?:
            requireUnsafe(for: name, at: nameRange)
            guard takesMemory(pointee, for: name, at: nameRange) else {
                return nil
            }
            return pointeePlace(at: holder, in: copy range).map {
                .place(($0, pointee))
            }

        // A method is called, never named as a value or a place.
        case .pointerMethod?:
            errors.report(NonPlaceName.function.error(naming: copy name, as: role), at: copy nameRange)
            return nil
        case .methods?:
            let method = NonPlaceName.method(of: typeName(of: holder.type))
            errors.report(method.error(naming: copy name, as: role), at: copy nameRange)
            return nil

        // A declaration that failed might have been the member's, and was reported there.
        case .failed?:
            errors.taint()
            return nil

        // The type has no member of the name.
        case nil:
            reportNoProperty(named: name, at: nameRange, of: holder)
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
    /// source writes at `range`. Reports a base that is neither, an index that isn't a UInt, and a base that names no
    /// place in the words for a position that names one as `role`.
    private func element(
        at indexExpr: borrowing Expr,
        of base: borrowing Expr,
        in range: consuming SourceLocation,
        as role: borrowing PlaceRole,
    ) -> TypedPlace? {
        // The base and the index are both checked, so each one's errors are reported; a literal index is a UInt.
        let holder = place(base, as: role)
        let mismatch = Expectation.Mismatch.always { _, found in .indexNotUInt(found: found) }
        let indexExpected = Expectation(.uint, at: .operand, mismatch: mismatch)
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
        count: borrowing UInt64,
        _ element: borrowing RayoType,
        in range: borrowing SourceLocation,
    ) -> TypedPlace {
        // An integer literal past the array's end is an error here, and any other index is checked as the program runs.
        // A literal that its type can't hold was reported.
        if case .integerLiteral(let value, let type) = index.kind,
           type.literalRange?.contains(value) == true,
           value >= count {
            // The element still means the trap that the index would reach, so the body keeps its meaning.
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
        let toInt = Signature(of: .conversion(from: .uint, to: .int))
        let conversion = toInt.target.call(passing: [index], to: toInt.parameters)
        let offset = CheckedExpr(kind: conversion, type: .int, range: index.range)

        // The element lies where the pointer advanced by the index points.
        let advanced = Signature(of: .advanced(of: copy pointee), calledOn: start)
        let call = advanced.target.call(passing: [offset], to: advanced.parameters)
        let address = CheckedExpr(kind: call, type: .pointer(copy pointee), range: copy range)
        return (CheckedPlace(root: .pointee(of: address, range: copy range)), copy pointee)
    }

    /// Reports that the value at `holder` has no property called `name`, which the source writes at `nameRange`.
    private func reportNoProperty(
        named name: borrowing String,
        at nameRange: borrowing SourceLocation,
        of holder: consuming TypedPlace,
    ) {
        let (place, type) = holder
        let code: ErrorCode = switch type {
        // An array has its count besides fields, and a pointer its pointee and its methods, so the error names the
        // property a member.
        case .array, .pointer:
            .noSuchMember(type: typeName(of: type), name: copy name)
        // Any other type's properties are fields alone.
        case .scalar, .void, .named:
            .noSuchField(type: typeName(of: type), field: copy name)
        }
        errors.report(missingMember(named: name, of: type, at: place, otherwise: code), at: copy nameRange)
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
        let (left, right) = widened(left, right)

        // Operands the operator doesn't take were reported.
        guard let result = resultType(of: op, left, right, spelled: spelled, in: range) else {
            return nil
        }
        return CheckedExpr(kind: .binary(op, left, right), type: result, range: range)
    }

    /// `left` and `right`, where integers of two widths meet at the wider: the narrower one widens to the other's type
    /// where it can.
    func widened(
        _ left: consuming CheckedExpr,
        _ right: consuming CheckedExpr,
    ) -> (left: CheckedExpr, right: CheckedExpr) {
        let wideLeft = TypeFit.fitted(left, to: right.type) ?? copy left
        let wideRight = TypeFit.fitted(right, to: wideLeft.type) ?? copy right
        return (wideLeft, wideRight)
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
        // Arithmetic takes two numbers of one type that has the operator, and gives a value of that type.
        case .arithmetic(let arithmetic):
            numberOperands(of: spelled, left, right, taking: arithmetic.operands, in: range) ? left.type : nil

        // An ordering takes two numbers of one type, and gives a Bool.
        case .comparison(.less),
            .comparison(.lessEqual),
            .comparison(.greater),
            .comparison(.greaterEqual):
            numberOperands(of: spelled, left, right, taking: .numbers, in: range) ? .bool : nil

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
        // Every scalar compares: a number or a Bool. So does a pointer, by its address.
        case .scalar, .pointer:
            true
        // A Void value holds nothing to compare, and a struct and an array have no `==`.
        case .void, .named, .array:
            false
        }
    }

    /// Whether `left` and `right` are of one type that `accepted` includes, reporting it when they aren't.
    func numberOperands(
        of spelled: String,
        _ left: CheckedExpr,
        _ right: CheckedExpr,
        taking accepted: NumberOperands,
        in range: SourceLocation,
    ) -> Bool {
        // Two numbers of one type pass.
        let areAccepted = accepted.includes(left.type) && accepted.includes(right.type)
        if areAccepted && left.type == right.type {
            return true
        }

        // Two numbers of types neither of which widens to the other are reported as such.
        let (leftName, rightName) = (typeName(of: left.type), typeName(of: right.type))
        let code: ErrorCode = if areAccepted {
            .operandsDiffer(op: spelled, left: leftName, right: rightName)
        } else if accepted == .integers {
            .integerOperands(op: spelled, left: leftName, right: rightName)
        } else {
            .numberOperands(op: spelled, left: leftName, right: rightName)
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
