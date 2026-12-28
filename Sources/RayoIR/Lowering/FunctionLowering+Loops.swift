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
            value: .counter,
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
        // Hold the array until the loop ends, and the temporaries of its expression with it.
        let range = array.value.range
        builder.declare(array.local)
        if builder.isReference(array.local) {
            noteDeclaration(of: array.local)
        }
        compute(array.value, into: Destination(Place(root: .local(array.local)), at: range))

        // Start at the first element.
        let index = builder.newTemporary(.uint)
        let counter = Destination(Place(root: .local(index)), at: range)
        builder.emit(.operand(.constant(.integer(0, .uint))), into: counter, range: range)

        // Go through the elements up to the last, each taken as the array gives it.
        switch array.elementUse {
        case .move:
            lower(loop, taking: RemainingElements(in: array.local, from: index), of: array)
        case .borrow:
            lower(loop, lending: array, by: .read, at: index)
        case .lendForChange:
            lower(loop, lending: array, by: .modify, at: index)
        }
    }

    /// Lowers `loop`, each pass of which takes the first of `elements`, those left in `array`. Every way out of the
    /// loop drops the rest.
    private mutating func lower(
        _ loop: borrowing CheckedForLoop,
        taking elements: consuming RemainingElements,
        of array: borrowing HeldArray,
    ) {
        // A `return` leaves the loop from inside a pass, and drops the elements there.
        openScope(.block)
        hold(.remaining(copy elements, at: array.value.range))
        let next = PassValue.next(copy elements, of: array.element)
        lowerHalfOpen(loop, in: Passes(over: array, countedBy: elements.counter, value: next))

        // The loop's end and a `break` meet after the passes.
        closeScope()
    }

    /// Lowers `loop`, each pass of which refers to the element of `array` at the index that `counter` holds, by an
    /// access of `kind`. The array keeps every element.
    private mutating func lower(
        _ loop: borrowing CheckedForLoop,
        lending array: borrowing HeldArray,
        by kind: consuming AccessKind,
        at counter: consuming LocalID,
    ) {
        let held = Place(root: builder.isReference(array.local) ? .referent(of: array.local) : .local(array.local))
        let element = LentElement(array: held, counter: copy counter, type: array.element, kind: kind)
        lowerHalfOpen(loop, in: Passes(over: array, countedBy: counter, value: .lent(element)))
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
        if !passes.value.countsItself {
            increaseCounter(of: passes)
        }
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
        // Give the pass its value, which ends with the pass.
        let exitTarget = jumpTarget(copy exit)
        openScope(.block)
        startPass(of: passes, naming: loop.name)

        // Hold an array that the loop borrows until the pass ends. Only a jump out of the loop leaves it.
        if case .lent(let element) = passes.value {
            hold(.place(element.array, at: passes.range))
        }

        // Run the body, where a jump in it or in the condition belongs to this loop. Every way on to the next pass
        // goes through the block where this pass ends what it holds.
        loops.append(Loop(next: jumpTarget(copy next), exit: exitTarget))
        test(loop.condition, otherwise: next)
        lowerBlock(loop.body)
        loops.removeLast()

        // Go on to the next pass. A borrowed array stays so until then, whatever the body used of it.
        builder.end(with: .goto(copy next), continuingIn: copy next)
        closeScope()
    }

    /// Goes on where `condition` holds, a loop's `where` clause, and to `failed` where it doesn't. A loop without one
    /// goes on for every pass.
    private mutating func test(_ condition: borrowing CheckedExpr?, otherwise failed: borrowing BlockID) {
        guard let condition = copy condition else {
            return
        }
        let body = builder.newBlock()
        let holds = self.condition(condition)
        builder.end(with: .branch(holds, then: body, otherwise: copy failed), continuingIn: body)
    }

    /// Starts a pass of `passes` by giving its value to `name`: a reference to an element that the loop lends, or a
    /// value whose parts the body may change, which the innermost scope then owns. A pass with no name still takes the
    /// element that it would give.
    private mutating func startPass(of passes: borrowing Passes, naming name: borrowing LoopName?) {
        // Start the life of the name's local.
        let name = copy name
        let local = local(holding: passes.value, named: name)
        let range = name?.range ?? passes.range
        let destination = local.map { [range] in Destination(Place(root: .local($0)), at: range) }

        // Have it refer to the value or hold it.
        switch passes.value {
        case .counter:
            if let destination {
                builder.emit(.operand(.read(passes.counter, at: range)), into: destination, range: range)
            }
        case .lent(let element):
            if let destination {
                refer(destination, to: element.place, of: element.type, lent: element.kind, at: range)
            }
        case .next(let elements, _):
            builder.emit(.nextElement(elements), into: destination, range: range)
        }
        if let local {
            own(local, at: range)
        }
    }

    /// Starts the life of the local that holds a pass's `value`: that of `name`, or, without a name, a temporary for an
    /// element that has something to destroy. Any other value without a name needs none.
    private mutating func local(
        holding value: borrowing PassValue,
        named name: borrowing LoopName?,
    ) -> LocalID? {
        if let name = copy name {
            builder.declare(name.local)
            return name.local
        }
        guard case .next(_, let element) = copy value, types.needsDestroying(element) else {
            return nil
        }
        return builder.newTemporary(element)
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

    let value: PassValue
}

private extension Passes {
    /// The passes of a loop over `array`, one for each index that `counter` holds below the count, each given `value`.
    init(over array: borrowing HeldArray, countedBy counter: consuming LocalID, value: consuming PassValue) {
        self.init(
            counter: Place(root: .local(counter)),
            end: .constant(.integer(Int128(array.count), .uint)),
            type: .uint,
            range: array.value.range,
            value: value,
        )
    }
}

/// What each pass of a loop is given.
private enum PassValue {
    /// The integer that the counter has come to.
    case counter
    /// The element at the counter, which its array keeps.
    case lent(LentElement)
    /// The first element left in an array that the loop owns, which the pass takes, and its type.
    case next(RemainingElements, of: RayoType)

    /// Whether giving a pass the value moves the counter past it.
    var countsItself: Bool {
        switch self {
        case .counter,
            .lent:
            false
        case .next:
            true
        }
    }
}

/// The element of an array at a loop's counter, which the loop lends its name.
private struct LentElement {
    let array: Place
    /// Holds the element's index.
    let counter: LocalID
    let type: RayoType
    /// What the name may do with the element.
    let kind: AccessKind

    var place: Place {
        array.appending(.elementAt(counter))
    }
}
