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

        // Another target's reads keep each local in use, and do nothing when they run.
        case .otherTargetReads(let locals):
            for local in locals {
                builder.emit(.keepInUse(local))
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

    /// Starts the life of `local`, which the source declares at `range`, and stores `value` in it when there is one.
    mutating func lowerDeclaration(
        of local: consuming LocalID,
        at range: consuming SourceLocation,
        givenBy value: consuming CheckedExpr?,
    ) {
        // Declare the local.
        builder.declare(local)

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

        // Leave what holds each subject, and return the value, which the caller takes.
        leaveHeldSubjects(downTo: 0)
        leave(with: .return(result.map { taking($0) }))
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

    /// Keeps each held subject in use here without reading it, since names for its parts may be borrowed for change.
    private mutating func keepHeldSubjectsInUse() {
        for held in heldSubjects {
            builder.emit(.keepInUse(held.local))
        }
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

        // Enter the loop at its header, which tests the condition and goes on to the body or the exit. A loop that
        // never ends reaches no later use of the subjects held around it, so its header keeps them in use.
        builder.end(with: .goto(header), continuingIn: header)
        if alwaysHolds {
            keepHeldSubjectsInUse()
        }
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
