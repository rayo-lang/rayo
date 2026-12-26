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

        // An assignment computes its value into its place.
        case .assign(let target, let value):
            compute(value, into: Destination(place(of: target), at: target.range))

        // A compound assignment applies its operator to its place and the value.
        case .compoundAssign(let target, let op, let value):
            lowerCompoundAssign(target, op, value)

        // A `while` loops through blocks of its own.
        case .whileStmt(let condition, let alwaysHolds, let body):
            lowerWhile(condition, alwaysHolds: alwaysHolds, body)

        // So does a `for`.
        case .forStmt(let loop):
            lowerFor(loop)

        // A scope's statements run where it stands.
        case .scope(let statements):
            lower(statements)

        // Another target's reads mark each local apart, and do nothing when they run.
        case .otherTargetReads(let locals):
            for local in locals {
                builder.emit(.otherTargetRead(local))
            }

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

    /// Lowers `target op= value` as `target = target op value`, with the target's place, each index in it included,
    /// worked out once, before the value is evaluated.
    private mutating func lowerCompoundAssign(
        _ target: borrowing CheckedPlace,
        _ op: consuming ArithmeticOperator,
        _ value: borrowing CheckedExpr,
    ) {
        // Read the target's value before the value is evaluated, at once where the value may change places. The
        // operator keeps its operands' type, so the value's type is the target's.
        let place = place(of: target)
        let current = Operand.read(place, at: target.range)
        let left = value.mayChangePlaces ? readNow(current, of: value.type, at: target.range) : current

        // Evaluate the value.
        let operand = operand(of: value)

        // Apply the operator to the two, and store its result in the target's place.
        let destination = Destination(place, at: target.range)
        let value = Rvalue.binary(.arithmetic(op), left, operand)
        builder.emit(value, into: destination, range: target.range)
    }

    /// Starts the life of `local`, which the source declares at `range`, and stores `value` in it when there is one.
    mutating func lowerDeclaration(
        of local: consuming LocalID,
        at range: consuming SourceLocation,
        givenBy value: consuming CheckedExpr?,
    ) {
        // Declare the local.
        builder.emit(.declare(local))

        // A local declared without a value holds none until it is assigned.
        guard let value else {
            return
        }
        compute(value, into: Destination(Place(root: .local(local)), at: range))
    }

    /// Leaves the function with `value`, and all the code that holds a subject with it.
    private mutating func lowerReturn(_ value: consuming CheckedExpr?) {
        // Take the result out of a held subject before the subject is used again, which ends the borrows of its parts.
        // A temporary has the result already.
        let type = value?.type
        var result = value.flatMap { returnedOperand(of: $0) }
        if let operand = result, let type, let range = value?.range, !heldSubjects.isEmpty, !readsTemporary(operand) {
            result = readNow(operand, of: type, at: range)
        }

        // Leave what holds each subject, and return.
        leaveHeldSubjects(downTo: 0)
        leave(with: .return(result))
    }

    /// Whether `operand` is the whole value of a temporary that lowering made.
    private func readsTemporary(_ operand: borrowing Operand) -> Bool {
        guard let place = operand.place, place.steps.isEmpty, case .local(let local) = place.root else {
            return false
        }
        return builder.isTemporary(local)
    }

    /// Reads `place`, the subject of a match or a loop, and drops what it reads. The subject must then hold a value,
    /// and a borrow of it lasts until here.
    mutating func keepAlive(_ place: consuming Place, at range: consuming SourceLocation) {
        builder.emit(.operand(.read(consume place, at: range)), into: nil, range: range)
    }

    /// Goes to `target`, and leaves the code that holds a subject which `target` doesn't.
    private mutating func jump(to target: consuming JumpTarget) {
        leaveHeldSubjects(downTo: target.heldCount)
        leave(with: .goto(target.block))
    }

    /// Uses each held subject but the first `count`, the innermost first, where a jump leaves the code that holds it.
    private mutating func leaveHeldSubjects(downTo count: consuming Int) {
        for held in heldSubjects.dropFirst(count).reversed() {
            switch held {
            // A place is borrowed until here, and the borrows of its parts have ended by then.
            case .place(let place, let range):
                keepAlive(place, at: range)
            case .remaining(let elements, let range):
                builder.emit(.drop(elements, at: range))
            }
        }
    }

    /// Ends the current block with `terminator`, which jumps away from it, and goes on in a block of its own that no
    /// path reaches, where the code after the jump is lowered.
    private mutating func leave(with terminator: consuming Terminator) {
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
        let heldCount = heldSubjects.count
        loops.append(Loop(
            next: JumpTarget(block: header, heldCount: heldCount),
            exit: JumpTarget(block: exit, heldCount: heldCount),
        ))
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
