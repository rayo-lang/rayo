import RayoCheckedModule
import RayoSource

/// Lowers statements, the loops and jumps among them included.
extension FunctionLowering {
    /// Lowers `statements`, the whole of a block, whose locals end with the block. Computes `value`, where the block
    /// ends in one, into `destination` before they do.
    mutating func lowerBlock(
        _ statements: borrowing [CheckedStmt],
        endingIn value: borrowing CheckedExpr? = nil,
        into destination: consuming Destination? = nil,
    ) {
        openScope(.block)
        lower(copy statements)

        // The block may end in no value.
        if let value = copy value {
            startLastExpression()
            compute(value, into: destination)
        }
        closeScope()
    }

    /// Lowers `statements` in the innermost scope, which owns the values of the locals they declare.
    mutating func lower(_ statements: consuming [CheckedStmt]) {
        for statement in statements {
            lower(statement)
        }
    }

    private mutating func lower(_ statement: consuming CheckedStmt) {
        switch statement {
        // An expression statement, `_ =` included, computes its value and drops it.
        case .expression(let expr):
            inScope(.statement) { $0.compute(expr, into: nil) }

        // A declaration starts its local's life.
        case .binding(let local, let range, let value):
            lowerDeclaration(of: local, at: range, givenBy: value)

        // An assignment computes its value into its place.
        case .assign(let target, let value):
            inScope(.statement) { $0.lowerAssignment(to: target, value) }

        // A compound assignment applies its operator to its place and the value.
        case .compoundAssign(let target, let op, let value):
            inScope(.statement) { $0.lowerCompoundAssign(target, op, value) }

        // A `while` loops through blocks of its own.
        case .whileStmt(let condition, let alwaysHolds, let body):
            lowerWhile(condition, alwaysHolds: alwaysHolds, body)

        // So does a `for`, which keeps the temporaries of what it goes over until it ends.
        case .forStmt(let loop):
            inScope(.statement) { $0.lowerFor(loop) }

        // A scope's statements run where it stands.
        case .scope(let statements):
            lowerBlock(statements)

        // So do those of the branch that a `static if` takes, where the runs on other targets part from this one.
        case .staticIf(let taken, let elsewhere):
            lowerStaticIf(taking: taken, elsewhere: elsewhere)

        // Another target's run that leaves here does nothing on this one either.
        case .otherTargetExit(let exit):
            builder.emit(.leaveOnOtherTarget(path(leavingBy: exit)))

        // A `break` goes to the innermost loop's exit.
        case .breakStmt:
            jump(to: innermostLoop.exit)

        // A `continue` goes on to the innermost loop's next pass, which still has the loop's subject.
        case .continueStmt:
            jump(to: innermostLoop.next)

        // A `return` leaves the function.
        case .returnStmt(let value):
            lowerReturn(value)
        }
    }

    /// Lowers `target = value`. Where the place's old value has something to destroy, the new one takes its place
    /// before it is destroyed.
    private mutating func lowerAssignment(to target: borrowing CheckedPlace, _ value: borrowing CheckedExpr) {
        // Any other value is computed into its place.
        let destination = Destination(place(of: target), at: target.range)
        guard types.needsDestroying(value.type) else {
            compute(value, into: destination)
            return
        }

        // Compute the new value while the place keeps the old one. The statement holds it like any other temporary.
        let new = newTemporary(value.type, at: value.range) { [value = copy value] in $0.compute(value, into: $1) }

        // Take the old value out, and store the new one.
        let old = builder.newTemporary(value.type)
        builder.emit(.displace(destination.place, into: old, at: target.range))
        let moved = Operand.move(Place(root: .local(new)), at: value.range)
        builder.emit(.operand(moved), into: destination, range: value.range)

        // Destroy the old value once the place holds the new one.
        destroy(old, at: target.range)
    }

    /// Lowers `target op= value` as `target = target op value`, with the target's place, each index in it included,
    /// worked out once, before the value is evaluated, and read only after, so the operator applies to whatever the
    /// value's evaluation leaves there.
    private mutating func lowerCompoundAssign(
        _ target: borrowing CheckedPlace,
        _ op: consuming ArithmeticOperator,
        _ value: borrowing CheckedExpr,
    ) {
        // Work out the target's place, then evaluate the value.
        let place = place(of: target)
        let right = operand(of: value)

        // Read the target's value as the operator applies, and store the result in its place.
        let left = Operand.read(place, at: target.range)
        let result = Rvalue.binary(.arithmetic(op), left, right)
        builder.emit(result, into: Destination(place, at: target.range), range: target.range)
    }

    /// Lowers a `static if` as the statements of the branch taken, `taken`, after a mark of what `runs` says that the
    /// runs on other targets do in their place.
    private mutating func lowerStaticIf(
        taking taken: borrowing [CheckedStmt],
        elsewhere runs: consuming OtherTargetRuns,
    ) {
        // Mark where those runs part from this one, and where each of them goes on.
        let end = builder.newBlock()
        let exits = exits(of: runs)
        builder.emit(.forkOnOtherTargets(OtherTargetFork(runs: runs, exits: exits, end: end)))

        // Lower the branch, and go on where they meet again.
        lowerBlock(taken)
        builder.end(with: .goto(end), continuingIn: end)
    }

    /// What each jump that one of `runs` makes out of its branch does from here, as a jump of its kind here would.
    private func exits(of runs: borrowing OtherTargetRuns) -> [RunJump: OtherTargetFork.Exit] {
        var exits: [RunJump: OtherTargetFork.Exit] = [:]
        for jump in runs.jumpsOut {
            // Find the scopes that the jump leaves. A `break` or a `continue` outside every loop is a mistake on the
            // target that compiles it, and goes nowhere.
            guard let (scopeCount, terminator) = destination(of: jump) else {
                continue
            }
            let ending = statementsEndingHeldValues(downTo: scopeCount)
            exits[jump] = OtherTargetFork.Exit(ending: ending, terminator: terminator)
        }
        return exits
    }

    /// How many scopes stay open where a run leaves by `jump` from here, and where it goes on, or nil for a jump that
    /// has no loop to leave.
    private func destination(of jump: borrowing RunJump) -> (scopeCount: Int, terminator: Terminator)? {
        switch jump {
        case .return:
            (0, .return(nil))
        case .break:
            loops.last.map { ($0.exit.scopeCount, .goto($0.exit.block)) }
        case .continue:
            loops.last.map { ($0.next.scopeCount, .goto($0.next.block)) }
        }
    }

    /// The path that a run on another target takes from here as it leaves by `exit`, to where a jump of its kind goes.
    private func path(leavingBy exit: borrowing OtherTargetExit) -> OtherTargetPath {
        // Find the scopes that the jump leaves.
        let (scopeCount, terminator): (Int, Terminator) = switch exit.jump {
        case .return:
            (0, .return(nil))
        case .break:
            (innermostLoop.exit.scopeCount, .goto(innermostLoop.exit.block))
        case .continue:
            (innermostLoop.next.scopeCount, .goto(innermostLoop.next.block))
        }

        // End them once the run has assigned the places it does, each where its local's name leads.
        return OtherTargetPath(
            overwritten: exit.overwritten.map { part in
                let root: PlaceRoot = builder.isReference(part.local) ? .referent(of: part.local) : .local(part.local)
                return Place(root: root, steps: part.fields.map { .field($0) })
            },
            ending: statementsEndingHeldValues(downTo: scopeCount),
            terminator: terminator,
            range: exit.range,
        )
    }

    /// Starts the life of `local`, which the source declares at `range`, and stores `value` in it when there is one.
    /// The innermost scope then owns the local's value.
    mutating func lowerDeclaration(
        of local: consuming LocalID,
        at range: consuming SourceLocation,
        givenBy value: consuming CheckedExpr?,
    ) {
        declare(copy local, at: copy range, givenBy: value)
        own(local, at: range)
    }

    /// Starts the life of `local`, which the source declares at `range`, and stores `value` in it when there is one, as
    /// a statement of its own.
    mutating func declare(
        _ local: consuming LocalID,
        at range: consuming SourceLocation,
        givenBy value: consuming CheckedExpr?,
    ) {
        // Declare the local.
        builder.declare(local)
        if builder.isReference(local) {
            noteDeclaration(of: local)
        }

        // A local declared without a value holds none until it is assigned.
        guard let value else {
            return
        }
        let destination = Destination(Place(root: .local(local)), at: range)
        inScope(.statement) { $0.compute(value, into: destination) }
    }

    /// Leaves the function with `value`, and every scope with it.
    private mutating func lowerReturn(_ value: consuming CheckedExpr?) {
        // Work the result out while every scope is still open.
        openScope(.statement)
        let result = value.flatMap { returnedOperand(of: $0) }

        // End what the scopes hold, and return the value, which the caller takes.
        endHeldValues(downTo: 0)
        leave(with: .return(result.map { taking($0) }))

        // No path goes on from here to the statement's end.
        scopes.removeLast()
    }

    /// The loop that a `break` or a `continue` belongs to, which the checker allows only inside one.
    private var innermostLoop: Loop {
        loops[loops.count - 1]
    }

    /// Lowers `value` to the operand a `return` leaves with, or, for a Void value, computes it for what it does
    /// and returns nil. No scope that ends before the function returns changes or ends the operand's value.
    private mutating func returnedOperand(of value: borrowing CheckedExpr) -> Operand? {
        // A Void value is no result.
        if value.type == .void {
            compute(value, into: nil)
            return nil
        }

        // One with something to destroy goes to a temporary that no scope holds.
        if types.needsDestroying(value.type) {
            let result = Place(root: .local(builder.newTemporary(value.type)))
            compute(value, into: Destination(result, at: value.range))
            return .read(result, at: value.range)
        }

        // Any other is taken out of its place before the scopes end, where they hold anything. A temporary has it
        // already.
        let result = operand(of: value)
        guard holdsValues, !readsTemporary(result) else {
            return result
        }
        return readNow(result, of: value.type, at: value.range)
    }

    private mutating func lowerWhile(
        _ condition: consuming CheckedExpr,
        alwaysHolds: consuming Bool,
        _ body: consuming [CheckedStmt]
    ) {
        // Make the loop's blocks: its header, its body, and its exit.
        let header = builder.newBlock()
        let bodyBlock = builder.newBlock()
        let exit = builder.newBlock()

        // Enter the loop at its header, which tests the condition and goes on to the body or the exit. A loop that
        // never ends reaches no later use of the subjects held around it, so its header keeps them in use.
        builder.end(with: .goto(header), continuingIn: header)
        if alwaysHolds {
            keepSubjectsInUse()
        }
        let test = headerTerminator(testing: condition, alwaysHolds: alwaysHolds, body: bodyBlock, exit: exit)
        builder.end(with: test, continuingIn: bodyBlock)

        // Lower the body with this loop innermost, so its `break` goes to `exit` and its `continue` to `header`.
        loops.append(Loop(next: jumpTarget(header), exit: jumpTarget(exit)))
        lowerBlock(body)
        loops.removeLast()

        // The body's end goes back to the header, and lowering goes on after the loop.
        builder.end(with: .goto(header), continuingIn: exit)
    }

    /// Lowers `condition` into the current block, and returns the terminator that goes on from a loop's header to
    /// `body` when the condition holds and to `exit` when it doesn't. A condition that always holds isn't evaluated,
    /// and the header goes on to `body` alone, since only a `break` reaches the exit.
    private mutating func headerTerminator(
        testing condition: consuming CheckedExpr,
        alwaysHolds: consuming Bool,
        body: consuming BlockID,
        exit: consuming BlockID,
    ) -> Terminator {
        if alwaysHolds {
            return .goto(body)
        }
        return .branch(self.condition(condition), then: body, otherwise: exit)
    }
}
