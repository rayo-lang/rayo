import RayoCheckedModule
import RayoSource

/// Lowers expressions, from the current block on, as the operations that compute them and the operands that hold
/// their values.
extension FunctionLowering {
    /// Lowers `expr` as the computation of its value into `destination`, or, where `destination` is nil, of a value
    /// that is dropped. A destination that is a reference is given the place of the value instead.
    mutating func compute(_ expr: borrowing CheckedExpr, into destination: consuming Destination?) {
        let reference = destination.flatMap { reference(at: $0) }
        switch expr.kind {
        // The statement destroys a value that it drops as it ends. It holds the value itself, so a block, or a branch,
        // that gives one ends its locals first.
        case _ where destination == nil && makesValueToDestroy(expr):
            _ = temporary(holding: expr)

        // An `if` or a match with any other value to drop runs one of its branches, and computes that branch's value
        // for what it does, so a Void one needs no temporary. Where a reference is given the value's place, the branch
        // that runs gives it, so the reference depends on the access of whichever branch ran.
        case .if where destination == nil || reference != nil,
            .match where destination == nil || reference != nil:
            lowerBranches(of: expr, into: destination)

        // A block that exits in its statements never writes a result.
        case .block(let statements, let value):
            lowerBlock(statements, endingIn: value, into: destination)

        // Any other value is one operation, whose operands are computed first. A reference is given where it lies.
        default:
            if let destination, let reference, case .place(let place, .handOn) = expr.kind {
                handOn(place, of: expr.type, at: expr.range, through: reference, into: destination)
            } else if let destination, let reference {
                refer(reference, at: destination, to: expr)
            } else if let destination {
                builder.emit(taking(rvalue(of: expr)), into: destination, range: expr.range)
            } else {
                builder.emit(rvalue(of: expr), into: nil, range: expr.range)
            }
        }
    }

    /// Whether `expr` gives a value of its own that has something to destroy, and not one that its place keeps.
    private func ownsValue(_ expr: borrowing CheckedExpr) -> Bool {
        guard types.needsDestroying(expr.type) else {
            return false
        }
        return if case .place(_, let use) = expr.kind {
            use == .move
        } else {
            true
        }
    }

    /// Whether `expr` gives a value of its own that has something to destroy, whichever of its branches runs. Only a
    /// statement already reported as leaving its value unused may end in a branch that lends a place, which keeps it.
    private func makesValueToDestroy(_ expr: borrowing CheckedExpr) -> Bool {
        ownsValue(expr) && !expr.lendsPlace
    }

    /// The local that `destination` is the whole of, where it is a reference.
    private func reference(at destination: borrowing Destination) -> LocalID? {
        guard destination.place.steps.isEmpty, let local = destination.place.local, builder.isReference(local) else {
            return nil
        }
        return local
    }

    /// Has `reference`, which `destination` is the whole of, refer to the place that `expr` borrows or lends, or
    /// consumes where the reference is taken, or, for any other value, to a new temporary that holds it. A temporary
    /// that holds the place lives for as long as the reference may be used, though only one path may fill it.
    private mutating func refer(
        _ reference: consuming LocalID,
        at destination: consuming Destination,
        to expr: borrowing CheckedExpr,
    ) {
        // Find the place, and what the source has a reference of its own do with it.
        let parts = handedOnParts[reference] ?? []
        let (place, borrow): (Place, AccessKind) = switch expr.kind {
        case _ where !parts.isEmpty:
            (self.place(ofPartsHandedOn: parts, in: expr, namedBy: reference), .read)
        case .place(let place, .borrow),
            .place(let place, .lend):
            (self.place(of: place, namedBy: reference), .read)
        case .place(let place, .lendForChange):
            (self.place(of: place, namedBy: reference), .modify)
        case .consume(let place) where builder.isTakenReference(reference):
            (self.place(consuming: place, of: expr.type, at: expr.range, through: reference), .read)
        default:
            (Place(root: .local(temporary(holding: expr, namedBy: reference))), .read)
        }

        // Have the reference refer to it. One that lowering adds only leads the code after the branches to the place,
        // which that code then borrows, reads or moves out of itself.
        let kind = builder.isTemporaryReference(reference) ? .locate : borrow
        refer(destination, to: place, of: parts.first?.type ?? expr.type, lent: kind, at: expr.range)
    }

    /// The place that a call moves a value of `type` out of through `reference`, for a branch that consumes `place` at
    /// `range`: the place itself, or a new temporary where it lies in a local or a temporary of the branch. That place
    /// ends with the branch, so no code before the call can reach it, and its value moves out of it at once.
    private mutating func place(
        consuming place: borrowing CheckedPlace,
        of type: consuming RayoType,
        at range: consuming SourceLocation,
        through reference: borrowing LocalID,
    ) -> Place {
        // Find the place, which is the one to move out of unless the branch declares or makes what it starts from.
        let consumed = self.place(of: place)
        let isLocalOfBranch = builder.isDeclared(consumed.root.holder, after: reference)
        guard isLocalOfBranch || place.liesInOwnedTemporary else {
            return consumed
        }

        // Move the value out of the branch's own place, to where the reference may still lead once the branch ends.
        let temporary = newTemporary(type, at: copy range, namedBy: copy reference) { [range = copy range] in
            $0.builder.emit(.operand(.move(consumed, at: range)), into: $1, range: range)
        }
        return Place(root: .local(temporary))
    }

    /// Stores in `reference` the address of `place`, which holds a value of `type` and which the source names at
    /// `range`. The address is the one that an access of `kind` finds, and the reference depends on the access, which
    /// so lasts for as long as the reference is used.
    mutating func refer(
        _ reference: consuming Destination,
        to place: consuming Place,
        of type: consuming RayoType,
        lent kind: consuming AccessKind,
        at range: consuming SourceLocation,
    ) {
        // Begin the access, which finds the place once, with each index in it.
        let access = builder.begin(Access(copy kind, to: place, at: copy range))

        // Store the address the access found, and keep the access live while the reference is used.
        let address = Callee.builtin(.address(of: type, lent: kind == .modify ? .mutable : .shared))
        builder.emit(.call(address, arguments: [.access(access)]), into: reference, range: range)
        builder.emit(.depend(reference.place, on: access))
    }

    /// Lowers `expr` to an operand that holds its value, computing it into a new temporary unless it is a constant or
    /// a place.
    mutating func operand(of expr: borrowing CheckedExpr) -> Operand {
        switch expr.kind {
        // An integer is a constant operand.
        case .integerLiteral(let value, let type):
            .constant(.integer(value, type))
        // So are a float and a Bool.
        case .floatLiteral(let value, let type):
            .constant(.float(value, type))
        case .boolLiteral(let value):
            .constant(.bool(value))
        // A place written on its own is read where its position copies its value or is lent it, and moved out of
        // where its position takes the value.
        case .place(let place, let use):
            switch use {
            case .copy,
                .lend:
                .read(self.place(of: place), at: expr.range)
            // A part that a block hands on is found on the path that ran.
            case .handOn:
                .read(self.place(holding: expr), at: expr.range)
            case .move:
                .move(self.place(of: place), at: expr.range)
            case .borrow:
                preconditionFailure("a borrow is lowered into the local it declares, as no operand")
            case .lendForChange:
                preconditionFailure("a place lent for change is lent to a call or a reference, as no operand")
            }
        // An array's count is a constant, which the type of the array it counts fixes.
        case .arrayCount(let place, let count, _):
            arrayCount(of: place, fixedAt: count, at: expr.range)
        // `&&` evaluates its right operand only when its left one is true.
        case .shortCircuit(.and, let left, let right):
            shortCircuit(left, right, decidedWhenLeftIs: false, range: expr.range)
        // `||` evaluates its right operand only when its left one is false.
        case .shortCircuit(.or, let left, let right):
            shortCircuit(left, right, decidedWhenLeftIs: true, range: expr.range)
        // Any other value, an `if`, a match, a copy or a consume included, is computed into a temporary, from where it
        // is read. So a copy is made, and a move made, where the source writes it: a later operand that changes the
        // copied place leaves the copy as it was, and one that uses the consumed place finds it moved. Only an argument
        // that a call takes is moved later, as the call begins. A place that a branch lends is read where it lies.
        case .copy,
            .consume,
            .discriminant,
            .unary,
            .binary,
            .call,
            .if,
            .match,
            .arrayLiteral,
            .filledArray,
            .block(_, nil):
            .read(place(holding: expr), at: expr.range)
        // So is a value to destroy that a block makes, and one that only some of its paths make, which outlives the
        // block's own temporaries.
        case .block(_, let value?) where ownsValue(value) || expr.lendsPlace && expr.mayLieInTemporary:
            .read(place(holding: expr), at: expr.range)
        // The value of any other block is its operand, after its statements, so a place it ends in is read where the
        // operation that uses the block reads it.
        case .block(let statements, let value?):
            operand(of: value, after: statements)
        }
    }

    /// Lowers `place` to the IR place it names, finding its root where it is a value that no local holds, or the
    /// pointer it lies at where it lies at one, then each index of an element it steps into, in the order of its steps.
    /// `reference`, where given, is the one that will name the place.
    mutating func place(
        of place: borrowing CheckedPlace,
        namedBy reference: consuming LocalID? = nil,
    ) -> Place {
        // Find what the place starts from.
        let root: PlaceRoot = switch place.root {
        case .local(let local, _):
            builder.isReference(local) ? .referent(of: local) : .local(local)
        case .temporary(let value):
            self.place(holding: value, namedBy: reference).root
        case .pointee(let pointer, _):
            .pointee(of: temporary(holding: pointer))
        }

        // Evaluate dynamic indices in source order while building the projection once.
        var steps: [PlaceStep] = []
        steps.reserveCapacity(place.steps.count)
        for step in place.steps {
            steps.append(self.step(step))
        }
        return Place(root: root, steps: consume steps)
    }

    /// Lowers `step`, computing the index of an element it steps into where the IR can't write it.
    mutating func step(_ step: borrowing CheckedPlaceStep) -> PlaceStep {
        switch step {
        case .field(let index, _, _, _):
            .field(index)
        case .payload(let variant, let index, _):
            .payload(variant, index)
        case .element(let index, let count, _):
            elementStep(at: index, below: count)
        }
    }

    /// Lowers the step into the element at `index` of an array of `count` elements: one the IR writes where `index`
    /// is a UInt literal inside the array, and otherwise one at a new temporary that holds the index, which is
    /// computed once and checked against `count` where the source writes it.
    private mutating func elementStep(at index: consuming CheckedExpr, below count: consuming UInt64) -> PlaceStep {
        // A literal index inside the array needs no check. It names an element apart from those at other literals.
        // A literal outside the array was reported, and is checked as any other index is, as the trap it would reach.
        if case .integerLiteral(let value, _) = index.kind, (0..<Int128(copy count)).contains(value) {
            return .element(UInt64(value))
        }

        let checked = builder.newTemporary(.uint)
        let value = operand(of: index)
        let destination = Destination(Place(root: .local(checked)), at: index.range)
        builder.emit(.index(value, below: count), into: destination, range: index.range)
        return .elementAt(checked)
    }

    /// Lowers the count of the array that `place` holds, which the source writes at `range`, to the constant
    /// `count`. The array is read where the count is, and the read dropped, so the count is a use of the array, which
    /// must hold a value, though no code loads any of it. What naming the place does runs first, such as a call that
    /// gives its root or an index it checks.
    private mutating func arrayCount(
        of place: consuming CheckedPlace,
        fixedAt count: consuming UInt64,
        at range: consuming SourceLocation
    ) -> Operand {
        let array = self.place(of: place)
        builder.emit(.operand(.read(array, at: range)), into: nil, range: range)
        return .constant(.integer(Int128(count), .uint))
    }

    /// Lowers `expr` to a place that holds its value: a new temporary, or, where some branch lends a place, the place
    /// that a new reference names, which is the lent one or a temporary that holds another branch's value. So a lent
    /// place keeps its value. `reference`, where given, is the one that will name the place or a part of it.
    private mutating func place(
        holding expr: borrowing CheckedExpr,
        namedBy reference: consuming LocalID? = nil,
    ) -> Place {
        // A value that nothing lends has a temporary of its own.
        guard expr.lendsPlace else {
            return Place(root: .local(temporary(holding: expr, namedBy: reference)))
        }

        // Any other is found through a reference.
        let lent = newReference(to: expr.type, namedBy: reference)
        compute(expr, into: Destination(Place(root: .local(lent)), at: expr.range))
        return Place(root: .referent(of: lent))
    }

    /// Computes `expr` into a new temporary, or, for an `if` or a match, has the branch that runs compute its value
    /// there, and returns the temporary. `reference`, where given, is the one that will name the temporary or a part
    /// of it, and `scope`, where given instead, is the index of the scope that ends it.
    mutating func temporary(
        holding expr: borrowing CheckedExpr,
        endingWith scope: consuming Int? = nil,
        namedBy reference: consuming LocalID? = nil,
    ) -> LocalID {
        // Make the temporary.
        let expr = copy expr
        return newTemporary(expr.type, at: expr.range, endingWith: scope, namedBy: reference) { lowering, destination in
            // Each branch computes its value on its own path. Any other value is one operation.
            switch expr.kind {
            case .if, .match:
                lowering.lowerBranches(of: expr, into: destination)
            default:
                lowering.compute(expr, into: destination)
            }
        }
    }

    /// Lowers `expr` to the operation that computes its value, computing its operands first.
    private mutating func rvalue(of expr: borrowing CheckedExpr) -> Rvalue {
        switch expr.kind {
        // A constant or a place is an operand as it is, and so is `&&`, `||`, an `if` or a match, which lowers to
        // branches, and a block, which runs its statements first.
        case .integerLiteral,
            .floatLiteral,
            .boolLiteral,
            .place,
            .arrayCount,
            .shortCircuit,
            .if,
            .match,
            .block:
            .operand(operand(of: expr))
        // An enum's tag is read where the enum lies, and its payload isn't.
        case .discriminant(let subject):
            .operand(.read(place(of: subject).appending(.discriminant), at: expr.range))
        // A copy reads the place it copies, whatever its position does with the value.
        case .copy(let place):
            .operand(.read(self.place(of: place), at: expr.range))
        // A consume moves the value out of the place it names, whatever its position does with the value.
        case .consume(let place):
            .operand(.move(self.place(of: place), at: expr.range))
        // A unary operation applies to its operand, computed first.
        case .unary(let op, let value):
            .unary(op, operand(of: value))
        // The left operand is computed before the right one, in the order the source reads.
        case .binary(let op, let left, let right):
            .binary(
                op,
                operand(of: left, readBeforeChanges: pointers.mayChangePlaces(evaluating: right)),
                operand(of: right),
            )
        // So are the arguments of a call, from first to last.
        case .call(let callee, let arguments):
            .call(callee, arguments: passed(arguments, keepingAddresses: pointers[callee].mayKeepLentAddresses))
        // An array takes its elements, from first to last.
        case .arrayLiteral(let elements):
            .array(operands(of: elements), of: arrayShape(of: expr).element)
        // A filled array computes its value once, and copies it into each element.
        case .filledArray(let value):
            .filledArray(operand(of: value), count: arrayShape(of: expr).count)
        }
    }

    /// The count and element type of the array that `expr` makes.
    private func arrayShape(of expr: borrowing CheckedExpr) -> (count: UInt64, element: RayoType) {
        // Checking gives an array literal or a filled array an array type.
        guard case .array(let count, let element) = expr.type else {
            preconditionFailure("an array literal or a filled array makes an array")
        }
        return (count, element)
    }

    /// Lowers `arguments`, those of a call, to what the call passes, as each parameter's convention takes it: an owned
    /// value as an operand that takes it, a borrowed value as a constant or a read access to the place that holds it,
    /// and a mutable place as a modify access to it. Each access is addressed where the callee `keepsAddresses` of
    /// the places lent to it.
    private mutating func passed(
        _ arguments: borrowing [CheckedArgument],
        keepingAddresses keepsAddresses: consuming Bool,
    ) -> [CallArgument] {
        // Evaluate the arguments from left to right, saving each value whose place a later argument, or the call as it
        // begins, may change.
        let callChangesPlaces = arguments.contains(where: \.changesPlaceAsCallBegins)
        let changes = arguments.map { pointers.mayChangePlaces(passing: $0) }
        let changesFollow = anyFollows(changes.span)
        let evaluated = zip(arguments, changesFollow).map { evaluate($0, readBeforeChanges: $1 || callChangesPlaces) }

        // Begin the call's accesses, which are live as the call moves out the values it takes.
        return evaluated.map { argument in
            switch argument {
            case .value(let operand):
                .operand(operand)
            case .place(let place, let range, let kind):
                .access(builder.begin(Access(kind, to: place, at: range, isAddressed: keepsAddresses)))
            }
        }
    }

    /// Evaluates `argument`, and returns what the call passes for it, before the call begins. An owned value is read
    /// at once where `changesFollow` before the call uses it. A place that is lent or consumed is only found here, and
    /// is the call's to reach.
    private mutating func evaluate(
        _ argument: consuming CheckedArgument,
        readBeforeChanges changesFollow: consuming Bool,
    ) -> EvaluatedArgument {
        switch argument {
        case .borrowed(let value):
            .borrowing(operand(of: value))
        case .owned(let value):
            .value(taken(value, readBeforeChanges: changesFollow))
        case .mutable(let place):
            .place(self.place(of: place), at: place.range, .modify)
        }
    }

    /// Evaluates `value`, which a call takes, to the operand that gives it to the call. Where `value` consumes a place,
    /// or is a block that ends in doing so, the call itself moves the value out, so the arguments after it still find
    /// it there. So it does where `value` is, or ends in, an `if` or a match with a branch that ends so: the branch
    /// that runs only says where the value lies. A local that ends with the block or the branch gives its value up
    /// before, to a temporary that the call moves it out of.
    private mutating func taken(
        _ value: borrowing CheckedExpr,
        readBeforeChanges changesFollow: consuming Bool,
    ) -> Operand {
        switch value.kind {
        case .consume(let place):
            return .move(self.place(of: place), at: value.range)

        // The reference comes before all that the branches, and a block around them, declare. So whatever is declared
        // after it ends before the call.
        case .if where value.endsInBranchThatConsumes,
            .match where value.endsInBranchThatConsumes,
            .block where value.endsInBranchThatConsumes:
            let reference = newTakenReference(to: value.type)
            compute(value, into: Destination(Place(root: .local(reference)), at: value.range))
            return .move(Place(root: .referent(of: reference)), at: value.range)

        case .block(let statements, let result?) where result.endsInConsume:
            openScope(.block)
            lower(statements)
            startLastExpression()
            return taking(closeScope(giving: taken(result, readBeforeChanges: changesFollow), of: result))
        default:
            return taking(operand(of: value, readBeforeChanges: changesFollow))
        }
    }

    /// Lowers `expr`, an `if` or a match, computing the value of the branch that runs into `destination` as
    /// `compute(_:into:)` does.
    private mutating func lowerBranches(
        of expr: borrowing CheckedExpr,
        into destination: consuming Destination?,
    ) {
        switch expr.kind {
        case .if(let condition, let then, let otherwise):
            lowerIf(condition, then, otherwise, into: destination)
        case .match(let match):
            lowerMatch(match, into: destination)
        default:
            preconditionFailure("only an 'if' or a match has branches")
        }
    }

    /// Lowers `condition` and the branches it chooses between, computing the value of the branch that runs into
    /// `destination` as `compute(_:into:)` does.
    private mutating func lowerIf(
        _ condition: consuming CheckedExpr,
        _ then: consuming CheckedBranch,
        _ otherwise: consuming CheckedBranch,
        into destination: consuming Destination?,
    ) {
        // Compute the condition, whose temporaries end before a branch runs, and make the blocks of the two branches
        // and of the join after them.
        let conditionValue = self.condition(condition)
        let thenBlock = builder.newBlock()
        let elseBlock = builder.newBlock()
        let join = builder.newBlock()

        // Each branch runs its statements and computes its value, then goes on to the join.
        builder.end(with: .branch(conditionValue, then: thenBlock, otherwise: elseBlock), continuingIn: thenBlock)
        lower(then, into: copy destination)
        builder.end(with: .goto(join), continuingIn: elseBlock)
        lower(otherwise, into: destination)
        builder.end(with: .goto(join), continuingIn: join)
    }

    /// Lowers `condition`, which is a full statement of its own, to the operand that holds its value once its
    /// temporaries have ended.
    mutating func condition(_ condition: borrowing CheckedExpr) -> Operand {
        openScope(.statement)
        return closeScope(giving: operand(of: condition), of: condition)
    }

    /// Lowers `branch`'s statements in a scope of their own, then computes its value, where it gives one, into
    /// `destination`.
    mutating func lower(_ branch: borrowing CheckedBranch, into destination: consuming Destination?) {
        lowerBlock(branch.statements, endingIn: branch.value, into: destination)
    }

    /// Lowers `exprs`, evaluated left to right, to the operands that hold their values, for an operation that takes
    /// them.
    private mutating func operands(of exprs: borrowing [CheckedExpr]) -> [Operand] {
        let changes = exprs.map { pointers.mayChangePlaces(evaluating: $0) }
        let changesFollow = anyFollows(changes.span)
        return zip(exprs, changesFollow).map { taking(operand(of: $0, readBeforeChanges: $1)) }
    }

    /// `operand` as an operation that takes its value uses it: a move where it reads the whole of a temporary, and
    /// otherwise unchanged, since the source says whether its own places are moved or copied.
    func taking(_ operand: consuming Operand) -> Operand {
        guard readsTemporary(operand), case .read(let place, let range) = operand else {
            return operand
        }
        return .move(place, at: range)
    }

    /// `value`, which a place stores: moved out of the temporary that holds it, where one does.
    private func taking(_ value: consuming Rvalue) -> Rvalue {
        guard case .operand(let operand) = value else {
            return value
        }
        return .operand(taking(operand))
    }

    /// Whether `operand` is the whole value of a temporary, or of a hidden local that owns a subject.
    func readsTemporary(_ operand: borrowing Operand) -> Bool {
        guard let place = operand.place, place.steps.isEmpty, let local = place.local else {
            return false
        }
        return builder.isTemporary(local)
    }

    /// Lowers `expr` to an operand that holds its value. An operation reads a place's value only as it runs, so where
    /// code after `expr` may change places before then, the value is read into a new temporary at once.
    private mutating func operand(
        of expr: borrowing CheckedExpr,
        readBeforeChanges changesFollow: consuming Bool
    ) -> Operand {
        let operand = operand(of: expr)
        guard changesFollow, expr.isReadWhereUsed else {
            return operand
        }
        return readNow(operand, of: expr.type, at: expr.range)
    }

    /// `operand` where it is a constant, and otherwise its value, read into a new temporary of `type` at `range`.
    mutating func readNow(
        _ operand: consuming Operand,
        of type: consuming RayoType,
        at range: consuming SourceLocation
    ) -> Operand {
        guard operand.place != nil else {
            return operand
        }
        let value = Rvalue.operand(taking(operand))
        let temporary = newTemporary(type, at: copy range) { [range = copy range] in
            $0.builder.emit(value, into: $1, range: range)
        }
        return .read(Place(root: .local(temporary)), at: range)
    }

    /// For each of `flags`, whether any flag after it is true.
    private func anyFollows(_ flags: borrowing Span<Bool>) -> [Bool] {
        var follows = Array(repeating: false, count: flags.count)
        var seen = false
        for index in flags.indices.reversed() {
            follows[index] = seen
            seen = seen || flags[index]
        }
        return follows
    }

    private mutating func operand(
        of value: borrowing CheckedExpr,
        after statements: consuming [CheckedStmt]
    ) -> Operand {
        openScope(.block)
        lower(statements)
        startLastExpression()
        return closeScope(giving: operand(of: value), of: value)
    }

    /// Lowers `left && right` or `left || right` into branches, and returns an operand that holds the result: `left`
    /// when `left` is `decidingValue`, and otherwise `right`, which is evaluated only then.
    private mutating func shortCircuit(
        _ left: consuming CheckedExpr,
        _ right: consuming CheckedExpr,
        decidedWhenLeftIs decidingValue: consuming Bool,
        range: consuming SourceLocation,
    ) -> Operand {
        // The result starts as `left`'s value, which is the result when it is `decidingValue`.
        let result = Destination(Place(root: .local(builder.newTemporary(.bool))), at: copy range)
        let resultValue = Operand.read(result.place, at: range)
        let leftValue = taking(operand(of: left))
        builder.emit(.operand(leftValue), into: result, range: copy range)

        // A `left` that decides goes on to the join, and any other to a block of its own that evaluates `right`.
        let evaluateRight = builder.newBlock()
        let join = builder.newBlock()
        let branch: Terminator = decidingValue
            ? .branch(resultValue, then: join, otherwise: evaluateRight)
            : .branch(resultValue, then: evaluateRight, otherwise: join)
        builder.end(with: branch, continuingIn: evaluateRight)

        // There `right`'s value becomes the result, and both paths meet at the join, where lowering goes on.
        let rightValue = taking(operand(of: right))
        builder.emit(.operand(rightValue), into: result, range: range)
        builder.end(with: .goto(join), continuingIn: join)
        return resultValue
    }
}

private extension CheckedExpr {
    /// Whether the operand that holds the value reads a place as the operation that uses it runs: a place whose value
    /// its position copies or moves, or a block that ends in one. Any other value is computed into a temporary.
    var isReadWhereUsed: Bool {
        switch kind {
        case .place(_, .copy),
            .place(_, .move):
            true
        case .block(_, let value):
            value?.isReadWhereUsed == true
        default:
            false
        }
    }

    /// Whether the expression consumes a place, or is a block, or an `if` or a match with a branch, that ends in doing
    /// so.
    var endsInConsume: Bool {
        switch kind {
        case .consume:
            true
        case .block(_, let value):
            value?.endsInConsume == true
        case .if(_, let then, let otherwise):
            then.value?.endsInConsume == true || otherwise.value?.endsInConsume == true
        case .match(let match):
            match.arms.contains { $0.body.value?.endsInConsume == true }
        default:
            false
        }
    }

    /// Whether the expression is an `if` or a match with a branch that ends in consuming a place, or a block that ends
    /// in one.
    var endsInBranchThatConsumes: Bool {
        switch kind {
        case .if, .match:
            endsInConsume
        case .block(_, let value):
            value?.endsInBranchThatConsumes == true
        default:
            false
        }
    }
}

/// A call's argument once it is evaluated, before the call's accesses begin: what the call passes for it.
private enum EvaluatedArgument {
    /// A value the call passes as it is.
    case value(Operand)
    /// A place the call reaches through an access of the kind, which begins with the call's other accesses, and
    /// which the source names at the range.
    case place(Place, at: SourceLocation, AccessKind)

    /// What the call passes for a borrowed argument whose value `operand` gives: a constant as it is, and the place
    /// any other value lies in, through a read access.
    static func borrowing(_ operand: consuming Operand) -> EvaluatedArgument {
        guard case .read(let place, let range) = operand else {
            return .value(operand)
        }
        return .place(place, at: range, .read)
    }
}

private extension CheckedArgument {
    /// Whether the call changes a place for the argument as it begins: one it lends for change, or one that it moves
    /// the argument's value out of.
    var changesPlaceAsCallBegins: Bool {
        switch self {
        case .mutable:
            true
        case .owned(let value):
            value.endsInConsume
        case .borrowed:
            false
        }
    }
}
