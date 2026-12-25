import RayoCheckedModule
import RayoSource

/// Lowers a `for` loop to a counter and the blocks that test it, use it and add 1 to it.
extension FunctionLowering {
    mutating func lowerFor(_ loop: borrowing CheckedForLoop) {
        switch loop.subject {
        case .range(let range):
            lower(loop, over: range)
        case .array(let array):
            lower(loop, over: array)
        }
    }

    /// Lowers `loop`, whose counter goes through the integers of `range`, and gives each to the loop's name.
    private mutating func lower(_ loop: borrowing CheckedForLoop, over range: borrowing CheckedRange) {
        // Evaluate each bound once, the lower first. The counter starts at the lower one.
        let counter = Place(root: .local(temporary(holding: range.lower)))
        let end = Place(root: .local(temporary(holding: range.upper)))
        let passes = Passes(
            counter: counter,
            end: .read(end, at: range.range),
            type: range.type,
            range: range.range,
            value: counter,
            valueType: .scalar(range.type),
            subject: nil,
        )

        // Go through the integers up to the upper bound.
        if range.includesUpper {
            lowerClosed(loop, in: passes)
        } else {
            lowerHalfOpen(loop, in: passes)
        }
    }

    /// Lowers `loop`, whose counter goes through the indices of `array`, and gives each element to the loop's name. The
    /// counter stays below the count, so no index is checked.
    private mutating func lower(_ loop: borrowing CheckedForLoop, over array: borrowing HeldArray) {
        // Hold the array until the loop ends.
        let range = array.value.range
        lowerDeclaration(of: array.local, at: range, givenBy: array.value)
        let held = Place(root: builder.isReference(array.local) ? .referent(of: array.local) : .local(array.local))

        // Start at the first element.
        let index = builder.newTemporary(.uint)
        let counter = Place(root: .local(index))
        builder.emit(.operand(.constant(.integer(0, .uint))), into: Destination(counter, at: range), range: range)

        // Go through the elements up to the last.
        let passes = Passes(
            counter: counter,
            end: .constant(.integer(Int128(array.count), .uint)),
            type: .uint,
            range: range,
            value: held.appending(.elementAt(index)),
            valueType: array.element,
            subject: HeldPlace(place: held, range: range),
        )
        lowerHalfOpen(loop, in: passes)
    }

    /// Lowers `loop`, whose counter stops below its end. A pass runs only where the counter is there, so adding 1
    /// after it never overflows.
    private mutating func lowerHalfOpen(_ loop: borrowing CheckedForLoop, in passes: borrowing Passes) {
        let pass = builder.newBlock()
        let next = builder.newBlock()
        let exit = builder.newBlock()

        // Test once whether there is anything to go over.
        let holds = compareCounter(of: passes, .less)
        builder.end(with: .branch(holds, then: pass, otherwise: exit), continuingIn: pass)

        // Run the pass and count it, and leave once the counter is at its end.
        lowerPass(of: loop, in: passes, goingOnTo: next, exitingTo: exit)
        increaseCounter(of: passes)
        let holdsMore = compareCounter(of: passes, .less)
        builder.end(with: .branch(holdsMore, then: pass, otherwise: exit), continuingIn: exit)
    }

    /// Lowers `loop`, whose counter goes up to its end. A pass there is the last, and leaves the counter as it is,
    /// since the end may be the greatest value of its type.
    private mutating func lowerClosed(_ loop: borrowing CheckedForLoop, in passes: borrowing Passes) {
        let pass = builder.newBlock()
        let next = builder.newBlock()
        let step = builder.newBlock()
        let exit = builder.newBlock()

        // Test once whether the range holds anything.
        let holds = compareCounter(of: passes, .lessEqual)
        builder.end(with: .branch(holds, then: pass, otherwise: exit), continuingIn: pass)

        // Run the pass, and leave after the one at the end.
        lowerPass(of: loop, in: passes, goingOnTo: next, exitingTo: exit)
        let isLast = compareCounter(of: passes, .equal)
        builder.end(with: .branch(isLast, then: exit, otherwise: step), continuingIn: step)

        // Count any other.
        increaseCounter(of: passes)
        builder.end(with: .goto(pass), continuingIn: exit)
    }

    /// Lowers one pass of `loop`, at the value that the counter of `passes` has come to, and goes on in `next`. A
    /// `break` goes to `exit`.
    private mutating func lowerPass(
        of loop: borrowing CheckedForLoop,
        in passes: borrowing Passes,
        goingOnTo next: borrowing BlockID,
        exitingTo exit: borrowing BlockID,
    ) {
        // Give the name its value.
        if let name = loop.name {
            declare(name, for: passes.value, of: passes.valueType)
        }

        // Hold the array that the loop goes over until the pass ends. Only a jump out of the loop leaves it.
        let exitTarget = JumpTarget(block: copy exit, heldCount: heldPlaces.count)
        if let subject = passes.subject {
            heldPlaces.append(subject)
        }
        loops.append(Loop(next: JumpTarget(block: copy next, heldCount: heldPlaces.count), exit: exitTarget))

        // Skip the body where the condition fails. A jump in either belongs to this loop.
        if let condition = loop.condition {
            let body = builder.newBlock()
            let holds = operand(of: condition)
            builder.end(with: .branch(holds, then: body, otherwise: copy next), continuingIn: body)
        }
        lower(loop.body)
        loops.removeLast()

        // Go on to the next pass. The array stays borrowed until then, whatever the body used of it.
        builder.end(with: .goto(copy next), continuingIn: copy next)
        if let subject = passes.subject {
            keepAlive(subject.place, at: subject.range)
            heldPlaces.removeLast()
        }
    }

    /// Declares `name` for the value of `type` in `value`: as a reference to it, or as an owner of a copy, whose parts
    /// the body may change.
    private mutating func declare(
        _ name: borrowing LoopName,
        for value: borrowing Place,
        of type: borrowing RayoType,
    ) {
        // Start the life of the name's local.
        builder.emit(.declare(name.local))
        let destination = Destination(Place(root: .local(name.local)), at: name.range)

        // Have it refer to the value, or hold a copy.
        switch name.use {
        case .borrow:
            refer(destination, to: copy value, of: copy type, lent: .read, at: name.range)
        case .lendForChange:
            refer(destination, to: copy value, of: copy type, lent: .modify, at: name.range)
        case .copy:
            builder.emit(.operand(.read(copy value, at: name.range)), into: destination, range: name.range)
        case .lend,
            .move:
            preconditionFailure("a loop's name refers to its value or holds a copy of it")
        }
    }

    /// Compares the counter of `passes` with its end by `op`, and gives the result.
    private mutating func compareCounter(
        of passes: borrowing Passes,
        _ op: consuming ComparisonOperator,
    ) -> Operand {
        let result = Place(root: .local(builder.newTemporary(.bool)))
        let range = passes.range
        let value = Rvalue.binary(.comparison(op), .read(passes.counter, at: range), passes.end)
        builder.emit(value, into: Destination(result, at: range), range: range)
        return .read(result, at: range)
    }

    /// Adds 1 to the counter of `passes`.
    private mutating func increaseCounter(of passes: borrowing Passes) {
        let range = passes.range
        let one = Operand.constant(.integer(1, passes.type))
        let value = Rvalue.binary(.arithmetic(.add), .read(passes.counter, at: range), one)
        builder.emit(value, into: Destination(passes.counter, at: range), range: range)
    }
}

/// How a loop counts its passes, and what each pass is given.
private struct Passes {
    /// Holds the integer that the loop has come to.
    let counter: Place
    /// What the counter goes up to.
    let end: Operand
    /// The type of both.
    let type: ScalarType
    /// Where the source writes the loop's subject.
    let range: SourceLocation

    /// Where the loop's name finds its value, and the value's type.
    let value: Place
    let valueType: RayoType
    /// The array that the loop goes over, or nil where it goes over a range.
    let subject: FunctionLowering.HeldPlace?
}
