import RayoCheckedModule
import RayoSource

/// Lowers a `for` loop to a counter and the blocks that test it, use it and add 1 to it.
extension FunctionLowering {
    mutating func lowerFor(_ loop: borrowing CheckedForLoop) {
        // Evaluate each bound once, the lower first. The counter starts at the lower one.
        let subject = loop.subject
        let counter = Counter(
            place: Place(root: .local(temporary(holding: subject.lower))),
            end: Place(root: .local(temporary(holding: subject.upper))),
            type: subject.type,
            range: subject.range,
        )

        // Go through the integers up to the upper bound.
        if subject.includesUpper {
            lowerClosed(loop, counting: counter)
        } else {
            lowerHalfOpen(loop, counting: counter)
        }
    }

    /// Lowers `loop`, whose range leaves its upper bound out. A pass runs only where the counter is below the bound, so
    /// adding 1 after it never overflows.
    private mutating func lowerHalfOpen(_ loop: borrowing CheckedForLoop, counting counter: borrowing Counter) {
        let pass = builder.newBlock()
        let next = builder.newBlock()
        let exit = builder.newBlock()

        // Test once whether the range holds anything.
        let holds = compare(counter, .less)
        builder.end(with: .branch(holds, then: pass, otherwise: exit), continuingIn: pass)

        // Run the pass and count it, and leave once the counter is at the bound.
        lowerPass(of: loop, counting: counter, in: Loop(next: next, exit: exit))
        increment(counter)
        let holdsMore = compare(counter, .less)
        builder.end(with: .branch(holdsMore, then: pass, otherwise: exit), continuingIn: exit)
    }

    /// Lowers `loop`, whose range holds its upper bound. A pass at that bound is the last, and leaves the counter as it
    /// is, since the bound may be the greatest value of its type.
    private mutating func lowerClosed(_ loop: borrowing CheckedForLoop, counting counter: borrowing Counter) {
        let pass = builder.newBlock()
        let next = builder.newBlock()
        let step = builder.newBlock()
        let exit = builder.newBlock()

        // Test once whether the range holds anything.
        let holds = compare(counter, .lessEqual)
        builder.end(with: .branch(holds, then: pass, otherwise: exit), continuingIn: pass)

        // Run the pass, and leave after the one at the upper bound.
        lowerPass(of: loop, counting: counter, in: Loop(next: next, exit: exit))
        let isLast = compare(counter, .equal)
        builder.end(with: .branch(isLast, then: exit, otherwise: step), continuingIn: step)

        // Count any other.
        increment(counter)
        builder.end(with: .goto(pass), continuingIn: exit)
    }

    /// Lowers one pass of `loop` at the integer that `counter` holds, and goes on in the block that `blocks` names for
    /// the next pass.
    private mutating func lowerPass(
        of loop: borrowing CheckedForLoop,
        counting counter: borrowing Counter,
        in blocks: consuming Loop,
    ) {
        // Give the name its own copy of the integer, which the body may change parts of.
        if let name = loop.name {
            builder.emit(.declare(name.local))
            let destination = Destination(Place(root: .local(name.local)), at: name.range)
            builder.emit(.operand(.read(counter.place, at: name.range)), into: destination, range: name.range)
        }

        // Skip the body where the condition fails. A jump in either belongs to this loop.
        loops.append(copy blocks)
        if let condition = loop.condition {
            let body = builder.newBlock()
            let holds = operand(of: condition)
            builder.end(with: .branch(holds, then: body, otherwise: blocks.next), continuingIn: body)
        }
        lower(loop.body)
        loops.removeLast()

        // Go on to the next pass.
        builder.end(with: .goto(blocks.next), continuingIn: blocks.next)
    }

    /// Compares `counter` with its end by `op`, and gives the result.
    private mutating func compare(_ counter: borrowing Counter, _ op: consuming ComparisonOperator) -> Operand {
        let result = Place(root: .local(builder.newTemporary(.bool)))
        let range = counter.range
        let value = Rvalue.binary(.comparison(op), .read(counter.place, at: range), .read(counter.end, at: range))
        builder.emit(value, into: Destination(result, at: range), range: range)
        return .read(result, at: range)
    }

    /// Adds 1 to `counter`.
    private mutating func increment(_ counter: borrowing Counter) {
        let range = counter.range
        let one = Operand.constant(.integer(1, counter.type))
        let value = Rvalue.binary(.arithmetic(.add), .read(counter.place, at: range), one)
        builder.emit(value, into: Destination(counter.place, at: range), range: range)
    }
}

/// What a loop counts its passes with.
private struct Counter {
    let place: Place
    /// Holds what the counter goes up to.
    let end: Place
    /// The type of both.
    let type: ScalarType
    /// Where the source writes the loop's subject.
    let range: SourceLocation
}
