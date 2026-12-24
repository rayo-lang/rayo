import RayoCheckedModule
import RayoSource

/// Lowers expressions, from the current block on, as the operations that compute them and the operands that hold
/// their values.
extension FunctionLowering {
    /// Lowers `expr` as the computation of its value into `destination`, or, where `destination` is nil, of a value
    /// that is dropped.
    mutating func compute(_ expr: borrowing CheckedExpr, into destination: consuming Destination?) {
        compute(expr, into: destination, borrowsPlaces: expr.borrowsPlaces)
    }

    /// Lowers `expr` as `compute(_:into:)` does, where `borrowsPlaces` says whether it borrows places. An `if` passes
    /// this on to its branches, which borrow places exactly when it does, so a nested `if` isn't walked again.
    private mutating func compute(
        _ expr: borrowing CheckedExpr,
        into destination: consuming Destination?,
        borrowsPlaces: consuming Bool,
    ) {
        switch expr.kind {
        // A borrow makes the reference it declares depend on what it borrows, so it needs the reference.
        case .place(let place, .borrow):
            borrow(place, of: expr.type, lent: .read, at: expr.range, into: destination)
        case .place(let place, .lendForChange):
            borrow(place, of: expr.type, lent: .modify, at: expr.range, into: destination)

        // An `if` whose value is dropped runs the branch its condition picks, and computes that branch's value for
        // what it does, so a Void `if` needs no temporary. An `if` whose branches borrow places has the branch that
        // runs compute its value into the reference itself, so it depends on the access of whichever branch ran.
        case .if(let condition, let then, let otherwise) where destination == nil || borrowsPlaces:
            lowerIf(condition, then, otherwise, into: destination, borrowsPlaces: borrowsPlaces)

        // A block that exits in its statements never writes a result.
        case .block(let statements, let value):
            lower(statements)
            if let value {
                compute(value, into: destination, borrowsPlaces: borrowsPlaces)
            }

        // Any other value is one operation, whose operands are computed first.
        default:
            builder.emit(rvalue(of: expr), into: destination, range: expr.range)
        }
    }

    /// Lowers the borrow of `place`, a place of `type` that the source names at `range`, into `destination`, the
    /// reference that names it from then on. The reference holds the address that an access of `kind` finds, and
    /// depends on the access, which so lasts for as long as the reference is used.
    private mutating func borrow(
        _ place: consuming CheckedPlace,
        of type: consuming RayoType,
        lent kind: consuming AccessKind,
        at range: consuming SourceLocation,
        into destination: consuming Destination?
    ) {
        // Checking lets only a declared reference borrow, and reports one given a place in a temporary.
        guard let destination, !place.liesInTemporary else {
            preconditionFailure("only a reference borrows a place, and never one that a temporary holds")
        }

        // Begin the access, which finds the place once, with each index in it.
        let borrowed = self.place(of: place)
        let access = builder.begin(Access(copy kind, to: borrowed, at: copy range))

        // Store the address the access found, and keep the access live while the reference is used.
        let address = Callee.builtin(.address(of: type, lent: kind == .read ? .shared : .mutable))
        builder.emit(.call(address, arguments: [.access(access)]), into: destination, range: range)
        builder.emit(.depend(destination.place, on: access))
    }

    /// Lowers `expr` to an operand that holds its value, computing it into a new temporary unless it is a constant or
    /// a place.
    mutating func operand(of expr: borrowing CheckedExpr) -> Operand {
        switch expr.kind {
        // An integer is a constant operand.
        case .integerLiteral(let value, let type):
            .constant(.integer(value, type))
        case .caseTag(let variant, let type):
            .constant(.integer(Int128(variant.index), type))
        // So is a Bool.
        case .boolLiteral(let value):
            .constant(.bool(value))
        // A place written on its own is read where its position copies its value or is lent it, and moved out of
        // where its position takes the value.
        case .place(let place, let use):
            switch use {
            case .copy,
                .lend:
                .read(self.place(of: place), at: expr.range)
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
        // Any other value, an `if`, a copy or a consume included, is computed into a temporary, from where it is read.
        // So a copy is made, and a move made, where the source writes it: a later operand that changes the copied
        // place leaves the copy as it was, and one that uses the consumed place finds it moved.
        case .copy,
            .consume,
            .discriminant,
            .unary,
            .binary,
            .call,
            .if,
            .arrayLiteral,
            .filledArray,
            .block(_, nil):
            .read(Place(root: .local(temporary(holding: expr))), at: expr.range)
        // A block's value is its operand, after its statements, so a place it ends in is read where the operation
        // that uses the block reads it.
        case .block(let statements, let value?):
            operand(of: value, after: statements)
        }
    }

    /// Lowers `place` to the IR place it names, computing its root into a new temporary where it is a value that no
    /// local holds, or the pointer it lies at where it lies at one, then each index of an element it steps into, in the
    /// order of its steps. The root's value is read, so a place that an `if`'s branch gives keeps its value.
    mutating func place(of place: borrowing CheckedPlace) -> Place {
        let root: PlaceRoot = switch place.root {
        case .local(let local, _):
            builder.isReference(local) ? .referent(of: local) : .local(local)
        case .temporary(let value):
            .local(temporary(holding: value))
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
    private mutating func step(_ step: borrowing CheckedPlaceStep) -> PlaceStep {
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
    private mutating func elementStep(at index: consuming CheckedExpr, below count: consuming Int) -> PlaceStep {
        // A literal index inside the array needs no check. It names an element apart from those at other literals.
        // A literal outside the array was reported, and is checked as any other index is, as the trap it would reach.
        if case .integerLiteral(let value, _) = index.kind, (0..<Int128(copy count)).contains(value) {
            return .element(Int(value))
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
        fixedAt count: consuming Int,
        at range: consuming SourceLocation
    ) -> Operand {
        let array = self.place(of: place)
        builder.emit(.operand(.read(array, at: range)), into: nil, range: range)
        return .constant(.integer(Int128(count), .uint))
    }

    /// Computes `expr` into a new temporary, or, for an `if`, has the branch that runs compute its value there, and
    /// returns the temporary.
    private mutating func temporary(holding expr: borrowing CheckedExpr) -> LocalID {
        // An `if` computes its value on the path of the branch that runs.
        if case .if(let condition, let then, let otherwise) = expr.kind {
            return lowerIf(condition, then, otherwise, intoTemporaryOf: expr.type, at: expr.range)
        }
        return lowerIntoTemporary(expr)
    }

    /// Lowers `expr` to the operation that computes its value, computing its operands first.
    private mutating func rvalue(of expr: borrowing CheckedExpr) -> Rvalue {
        switch expr.kind {
        // A constant or a place is an operand as it is, and so is `&&`, `||` or an `if`, which lowers to branches, and
        // a block, which runs its statements first.
        case .integerLiteral,
            .caseTag,
            .boolLiteral,
            .place,
            .arrayCount,
            .shortCircuit,
            .if,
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
            .binary(op, operand(of: left, readBeforeChanges: right.mayChangePlaces), operand(of: right))
        // So are the arguments of a call, from first to last.
        case .call(let callee, let arguments, let pointers):
            .call(callee, arguments: passed(arguments, keepingAddresses: pointers.mayKeepLentAddresses))
        // An array takes its elements, from first to last.
        case .arrayLiteral(let elements):
            .array(operands(of: elements), of: arrayShape(of: expr).element)
        // A filled array computes its value once, and copies it into each element.
        case .filledArray(let value):
            .filledArray(operand(of: value), count: arrayShape(of: expr).count)
        }
    }

    /// The count and element type of the array that `expr` makes.
    private func arrayShape(of expr: borrowing CheckedExpr) -> (count: Int, element: RayoType) {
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
        // Save values before a later argument can mutate their storage.
        let lendsForChange = arguments.contains(where: \.lendsForChange)
        let changes = arguments.map(\.mayChangePlaces)
        let changesFollow = anyFollows(changes.span)
        let evaluated = zip(arguments, changesFollow).map { evaluate($0, readBeforeChanges: $1 || lendsForChange) }

        // Begin accesses only after evaluating all arguments from left to right.
        return evaluated.map { argument in
            switch argument {
            case .value(let operand):
                .operand(operand)
            case .place(let place, let range, let kind):
                .access(builder.begin(Access(kind, to: place, at: range, isAddressed: keepsAddresses)))
            }
        }
    }

    /// Evaluates `argument`, and returns what the call passes for it, before the call's accesses begin. An owned
    /// value is read at once where a later argument may change places; a lent place is the call's to reach.
    private mutating func evaluate(
        _ argument: consuming CheckedArgument,
        readBeforeChanges changesFollow: consuming Bool,
    ) -> EvaluatedArgument {
        switch argument {
        case .borrowed(let value):
            .borrowing(operand(of: value))
        case .owned(let value):
            .value(operand(of: value, readBeforeChanges: changesFollow))
        case .mutable(let place):
            .place(self.place(of: place), at: place.range, .modify)
        }
    }

    /// Lowers `condition` and the branches it chooses between, computing the value of the branch that runs into a
    /// new temporary of `type` at `range`, and returns the temporary.
    private mutating func lowerIf(
        _ condition: consuming CheckedExpr,
        _ then: consuming CheckedBranch,
        _ otherwise: consuming CheckedBranch,
        intoTemporaryOf type: consuming RayoType,
        at range: consuming SourceLocation
    ) -> LocalID {
        let temporary = builder.newTemporary(type)
        // Only a reference borrows places, into its own local, so no branch whose value a temporary holds borrows one.
        let destination = Destination(Place(root: .local(temporary)), at: range)
        lowerIf(condition, then, otherwise, into: destination, borrowsPlaces: false)
        return temporary
    }

    /// Lowers `condition` and the branches it chooses between, computing the value of the branch that runs into
    /// `destination`, or dropping it where `destination` is nil. Where the branches borrow places, each computes its
    /// value straight into the reference that `destination` names.
    private mutating func lowerIf(
        _ condition: consuming CheckedExpr,
        _ then: consuming CheckedBranch,
        _ otherwise: consuming CheckedBranch,
        into destination: consuming Destination?,
        borrowsPlaces: consuming Bool,
    ) {
        // A match that only its subject's tag decides is one switch.
        if let selection = DiscriminantSwitch(copy condition, then: copy then, otherwise: copy otherwise) {
            lowerSwitch(consume selection, into: destination, borrowsPlaces: borrowsPlaces)
            return
        }

        // Compute the condition, and make the blocks of the two branches and of the join after them.
        let conditionValue = operand(of: condition)
        let thenBlock = builder.newBlock()
        let elseBlock = builder.newBlock()
        let join = builder.newBlock()

        // Each branch runs its statements and computes its value, then goes on to the join.
        builder.end(with: .branch(conditionValue, then: thenBlock, otherwise: elseBlock), continuingIn: thenBlock)
        lower(then, into: copy destination, borrowsPlaces: copy borrowsPlaces)
        builder.end(with: .goto(join), continuingIn: elseBlock)
        lower(otherwise, into: destination, borrowsPlaces: borrowsPlaces)
        builder.end(with: .goto(join), continuingIn: join)
    }

    /// Grouped cases share a block. Each arm writes to the same destination before control rejoins.
    private mutating func lowerSwitch(
        _ selection: consuming DiscriminantSwitch,
        into destination: consuming Destination?,
        borrowsPlaces: consuming Bool,
    ) {
        let selector = operand(of: selection.selector)
        let blocks = selection.arms.map { _ in builder.newBlock() }
        let fallback = builder.newBlock()
        let join = builder.newBlock()
        let targets = zip(selection.arms, blocks).flatMap { arm, block in
            arm.tags.map { SwitchTarget(value: $0, block: block) }
        }
        let dispatch = Terminator.switchInt(selector, cases: targets, otherwise: fallback)
        builder.end(with: dispatch, continuingIn: blocks[0])
        for (index, arm) in selection.arms.enumerated() {
            lower(arm.body, into: copy destination, borrowsPlaces: copy borrowsPlaces)
            let next = index + 1 < blocks.count ? blocks[index + 1] : fallback
            builder.end(with: .goto(join), continuingIn: next)
        }
        lower(selection.fallback, into: destination, borrowsPlaces: borrowsPlaces)
        builder.end(with: .goto(join), continuingIn: join)
    }

    /// Lowers `branch`'s statements, then computes its value, where it gives one, into `destination`.
    private mutating func lower(
        _ branch: borrowing CheckedBranch,
        into destination: consuming Destination?,
        borrowsPlaces: consuming Bool,
    ) {
        // Run its statements.
        lower(branch.statements)

        // A branch that gives no value computes none.
        guard let value = branch.value else {
            return
        }
        compute(value, into: destination, borrowsPlaces: borrowsPlaces)
    }

    /// Computes `expr`, an operation that is neither a place nor an `if`, into a new temporary that an operand reads,
    /// and returns the temporary.
    private mutating func lowerIntoTemporary(_ expr: borrowing CheckedExpr) -> LocalID {
        let temporary = builder.newTemporary(expr.type)
        compute(expr, into: Destination(Place(root: .local(temporary)), at: expr.range))
        return temporary
    }

    /// Lowers `exprs`, evaluated left to right, to the operands that hold their values.
    private mutating func operands(of exprs: borrowing [CheckedExpr]) -> [Operand] {
        let changes = exprs.map(\.mayChangePlaces)
        let changesFollow = anyFollows(changes.span)
        return zip(exprs, changesFollow).map { operand(of: $0, readBeforeChanges: $1) }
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
        let temporary = Place(root: .local(builder.newTemporary(type)))
        builder.emit(.operand(operand), into: Destination(temporary, at: copy range), range: copy range)
        return .read(temporary, at: range)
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
        lower(statements)
        return operand(of: value)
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
        let leftValue = operand(of: left)
        builder.emit(.operand(leftValue), into: result, range: copy range)

        // A `left` that decides goes on to the join, and any other to a block of its own that evaluates `right`.
        let evaluateRight = builder.newBlock()
        let join = builder.newBlock()
        let branch: Terminator = decidingValue
            ? .branch(resultValue, then: join, otherwise: evaluateRight)
            : .branch(resultValue, then: evaluateRight, otherwise: join)
        builder.end(with: branch, continuingIn: evaluateRight)

        // There `right`'s value becomes the result, and both paths meet at the join, where lowering goes on.
        let rightValue = operand(of: right)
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

    /// Whether the value is a place that its position borrows, or an `if` or a block that gives such places, as the
    /// branches of a `ref let`'s value do.
    var borrowsPlaces: Bool {
        switch kind {
        case .place(_, .borrow),
            .place(_, .lendForChange):
            true
        case .if(_, let then, let otherwise):
            [then.value, otherwise.value].contains { $0?.borrowsPlaces == true }
        case .block(_, let value):
            value?.borrowsPlaces == true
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
    /// Whether the call lends a place for change for the argument, through an access that begins with the call.
    var lendsForChange: Bool {
        if case .mutable = self {
            true
        } else {
            false
        }
    }
}
