import RayoCheckedModule
import RayoSource

/// Lowers statements, the loops and jumps among them included.
extension FunctionLowering {
    mutating func lower(_ statements: consuming [CheckedStmt]) {
        for statement in statements {
            lower(statement)
        }
    }

    private mutating func lower(_ statement: consuming CheckedStmt) {
        switch statement {
        // An expression statement, `_ =` included, computes its value and drops it.
        case .expression(let expr):
            compute(expr, into: nil)

        // A declaration starts its local's life.
        case .binding(let local, let range, let value):
            lowerDeclaration(of: local, at: range, givenBy: value)

        case .guardScope(let subject, let statements):
            let place = place(of: subject)
            guardSubjects.append((place, subject.range, loops.count))
            lower(statements)
            guardSubjects.removeLast()
            keepAlive(place, at: subject.range)

        // An assignment computes its value into its place.
        case .assign(let target, let value):
            compute(value, into: Destination(place(of: target), at: target.range))

        // A compound assignment applies its operator to its place and the value.
        case .compoundAssign(let target, let op, let value):
            lowerCompoundAssign(target, op, value)

        // A `while` loops through blocks of its own.
        case .whileStmt(let condition, let alwaysHolds, let body):
            lowerWhile(condition, alwaysHolds: alwaysHolds, body)

        // Another target's reads mark each local apart, and do nothing when they run.
        case .otherTargetReads(let locals):
            for local in locals {
                builder.emit(.otherTargetRead(local))
            }

        // A `break` goes to the innermost loop's exit.
        case .breakStmt:
            jump(with: .goto(innermostLoop.exit))

        // A `continue` goes back to the innermost loop's header.
        case .continueStmt:
            jump(with: .goto(innermostLoop.header))

        // A `return` leaves the function.
        case .returnStmt(let value):
            lowerReturn(value)
        }
    }

    /// Lowers `target op= value` as `target = target op value`, with the target's place, each index in it included,
    /// worked out once, before the value is evaluated.
    private mutating func lowerCompoundAssign(
        _ target: borrowing CheckedPlace,
        _ op: borrowing CheckedBinaryOperator,
        _ value: borrowing CheckedExpr,
    ) {
        // The target's value is read before the value is evaluated, at once where the value may change places. The
        // operator keeps its type, so the value's type is the target's.
        let place = place(of: target)
        let current = Operand.read(place, at: target.range)
        let left = value.mayChangePlaces ? readNow(current, of: value.type, at: target.range) : current
        let operand = operand(of: value)
        let destination = Destination(place, at: target.range)
        let value = Rvalue.binary(IRBinaryOperator(op), left, operand)
        builder.emit(value, into: destination, range: target.range)
    }

    /// Starts the life of `local`, which the source declares at `range`, and stores `value` in it when there is one.
    private mutating func lowerDeclaration(
        of local: consuming LocalID,
        at range: consuming SourceLocation,
        givenBy value: consuming CheckedExpr?
    ) {
        if let value, case .place(let source, .lendForChange) = value.kind {
            let borrowed = place(of: source)
            // A nested match reborrows its payload and keeps the enclosing match live.
            let access = builder.begin(Access(.modify, to: borrowed, at: copy range))
            let pointer = mutablePointer(for: local, to: value.type)
            let address = Place(root: .local(pointer))
            let callee = Callee.builtin(.address(of: value.type, lent: .mutable))
            let addressOfSubject = Rvalue.call(callee, arguments: [.access(access)])
            let destination = Destination(address, at: copy range)
            builder.emit(addressOfSubject, into: destination, range: range)
            builder.emit(.depend(address, on: access))
            return
        }
        builder.emit(.declare(local))

        // A local declared without a value holds none until it is assigned.
        guard let value else {
            return
        }
        compute(value, into: Destination(Place(root: .local(local)), at: range))
    }

    /// All alternatives of a grouped arm initialize the same pointer on separate control flow paths.
    private mutating func mutablePointer(for local: consuming LocalID, to type: consuming RayoType) -> LocalID {
        if let pointer = mutablePointers[local] {
            builder.emit(.declare(pointer))
            return pointer
        }
        let pointer = builder.newTemporary(.pointer(consume type))
        mutablePointers[local] = pointer
        return pointer
    }

    /// Leaves the function with `value`.
    private mutating func lowerReturn(_ value: consuming CheckedExpr?) {
        let result = if let value {
            returnedOperand(of: value)
        } else {
            nil as Operand?
        }
        jump(with: .return(result))
    }

    /// Reading the hidden subject extends its borrow through the last operation of the guard.
    private mutating func keepAlive(_ place: consuming Place, at range: consuming SourceLocation) {
        builder.emit(.operand(.read(consume place, at: range)), into: nil, range: range)
    }

    /// Ends the current block with `terminator`, which jumps away from it, and goes on in a block of its own that no
    /// path reaches, where the code after the jump is lowered.
    private mutating func jump(with terminator: consuming Terminator) {
        // A return leaves all guards. A break or continue may stay inside an outer guard.
        for subject in guardSubjects.reversed() {
            if case .goto = terminator, subject.loopDepth < loops.count {
                break
            }
            keepAlive(subject.place, at: subject.range)
        }

        let unreached = builder.newBlock()
        builder.end(with: terminator, continuingIn: unreached)
    }

    /// The loop that a `break` or a `continue` belongs to, which the checker allows only inside one.
    private var innermostLoop: Loop {
        loops[loops.count - 1]
    }

    /// Lowers `value` to the operand a `return` leaves with, or, for a Void value, computes it for what it does
    /// and returns nil.
    private mutating func returnedOperand(of value: borrowing CheckedExpr) -> Operand? {
        // A value of any other type is the result.
        guard value.type == .void else {
            return operand(of: value)
        }
        compute(value, into: nil)
        return nil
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

        // Enter the loop at its header, which tests the condition and goes on to the body or the exit.
        builder.end(with: .goto(header), continuingIn: header)
        let test = headerTerminator(testing: condition, alwaysHolds: alwaysHolds, body: bodyBlock, exit: exit)
        builder.end(with: test, continuingIn: bodyBlock)

        // Lower the body with this loop innermost, so its `break` goes to `exit` and its `continue` to `header`.
        loops.append(Loop(header: header, exit: exit))
        lower(body)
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
        return .branch(operand(of: condition), then: body, otherwise: exit)
    }
}
