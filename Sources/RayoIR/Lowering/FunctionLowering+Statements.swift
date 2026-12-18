import RayoCheckedProgram
import RayoSource

/// Lowers statements, the loops and jumps among them included.
extension FunctionLowering {
    mutating func lower(_ statements: [CheckedStmt]) {
        for statement in statements { lower(statement) }
    }

    private mutating func lower(_ statement: CheckedStmt) {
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

        // Another target's reads mark each local apart, and do nothing when they run.
        case .otherTargetReads(let locals):
            for local in locals { builder.emit(.otherTargetRead(local)) }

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
        _ target: CheckedPlace, _ op: CheckedBinaryOperator, _ value: CheckedExpr,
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
    private mutating func lowerDeclaration(of local: LocalID, at range: SourceRange, givenBy value: CheckedExpr?) {
        if let value, case .place(let source, .lendForChange) = value.kind {
            let borrowed = place(of: source)
            // Parts of the match subject already lie inside its exclusive access.
            if let root = source.local, mutablePlaces[root] != nil {
                mutablePlaces[local] = borrowed
                return
            }
            let access = builder.begin(Access(.modify, to: borrowed, at: range))
            let pointer = builder.newTemporary(.pointer(value.type))
            let address = Place(root: .local(pointer))
            let callee = Callee.builtin(.address(of: value.type, lent: .mutable))
            let addressOfSubject = Rvalue.call(callee, arguments: [.access(access)])
            builder.emit(addressOfSubject, into: Destination(address, at: range), range: range)
            builder.emit(.depend(address, on: access))
            mutablePlaces[local] = Place(root: .pointee(of: pointer))
            return
        }
        builder.emit(.declare(local))

        // A local declared without a value holds none until it is assigned.
        guard let value else { return }
        compute(value, into: Destination(Place(root: .local(local)), at: range))
    }

    /// Leaves the function with `value`.
    private mutating func lowerReturn(_ value: CheckedExpr?) {
        let result = if let value { returnedOperand(of: value) } else { nil as Operand? }
        jump(with: .return(result))
    }

    /// Ends the current block with `terminator`, which jumps away from it, and goes on in a block of its own that no
    /// path reaches, where the code after the jump is lowered.
    private mutating func jump(with terminator: Terminator) {
        let unreached = builder.newBlock()
        builder.end(with: terminator, continuingIn: unreached)
    }

    /// The loop that a `break` or a `continue` belongs to, which the checker allows only inside one.
    private var innermostLoop: Loop {
        loops[loops.count - 1]
    }

    /// Lowers `value` to the operand a `return` leaves with, or, for a Void value, computes it for what it does
    /// and returns nil.
    private mutating func returnedOperand(of value: CheckedExpr) -> Operand? {
        // A value of any other type is the result.
        guard value.type == .void else { return operand(of: value) }
        compute(value, into: nil)
        return nil
    }

    private mutating func lowerWhile(_ condition: CheckedExpr, alwaysHolds: Bool, _ body: [CheckedStmt]) {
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
        testing condition: CheckedExpr, alwaysHolds: Bool, body: BlockID, exit: BlockID,
    ) -> Terminator {
        if alwaysHolds { return .goto(body) }
        return .branch(operand(of: condition), then: body, otherwise: exit)
    }
}
