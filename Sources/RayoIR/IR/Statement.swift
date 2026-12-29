import RayoCheckedModule
import RayoSource

/// One step of a basic block, run in order with the block's other statements.
public enum Statement: Equatable, Sendable {
    /// Computes a value, and stores it in the destination, or drops it where there is none. The range is the source
    /// of the operation, where a panic in it is reported.
    case compute(destination: Destination?, value: Rvalue, range: SourceLocation)
    /// Starts the life of a local where the source declares it, or where lowering makes a temporary. The local holds
    /// no value until a statement stores one, whatever an earlier pass of a loop stored in it.
    case declare(LocalID)
    /// Ends the life of a local once no later statement uses it before a `declare` starts its life again, so that
    /// its storage may hold another local's value meanwhile.
    case retire(LocalID)
    /// Begins the access to a place, which the code then reaches the place through. The place is found here, once,
    /// whatever the code changes before the access ends.
    case begin(AccessID, Access)
    /// Ends the access, after which nothing reaches the place through it.
    case end(AccessID)
    /// Makes the value at the place depend on the access, so that the access stays live while the value is used, as
    /// a reference does on the access to the place it names.
    case depend(Place, on: AccessID)
    /// Keeps the local in use, and the place it names where it is a reference, though nothing reads either here.
    /// A match or a loop around a loop that never ends still holds them. It does nothing when it runs.
    case keepInUse(LocalID)
    /// Marks where the runs on other targets part from this one, and what each of them does from there. It keeps the
    /// locals that their code may read in use, and does nothing when it runs.
    case forkOnOtherTargets(OtherTargetFork)
    /// Marks where a run on another target takes a path of its own, so that the checks for unread values can follow it.
    /// It does nothing when it runs, and has no effects.
    case leaveOnOtherTarget(OtherTargetPath)
    /// Drops the elements left in a loop's array, which the source writes at the range, where a path leaves the loop:
    /// destroys each that has something to destroy, last first.
    case drop(RemainingElements, at: SourceLocation)
    /// Destroys what a place holds.
    case destroy(Destruction)
    /// Takes what the place holds, if anything, into the local, a temporary, before the next statement stores a new
    /// value in the place. The old value is then destroyed there. The range is where the source names the place.
    case displace(Place, into: LocalID, at: SourceLocation)
}

/// The operation a statement makes its value with, from its operands.
public enum Rvalue: Equatable, Sendable {
    /// The operand's value as it is, with no operation applied: a constant, or the value read or moved out of a
    /// place.
    case operand(Operand)
    /// An operator applied to one operand, such as negation.
    case unary(CheckedUnaryOperator, Operand)
    /// An operator applied to two operands, such as addition or a comparison.
    case binary(CheckedBinaryOperator, Operand, Operand)
    /// A call of a function, whose value is the function's result.
    case call(Callee, arguments: [CallArgument])
    /// An array of the operands' values, in order, each of the element type, which the array takes as its own.
    case array([Operand], of: RayoType)
    /// An array of `count` copies of the operand's value, each an element, which the operand keeps.
    case filledArray(Operand, count: UInt64)
    /// The operand's value, a UInt, as an index into an array of `count` elements, which panics with `index out of
    /// range` where the value is `count` or more.
    case index(Operand, below: UInt64)
    /// The first of the elements that a loop has left in the array it owns, moved out of the array. It adds 1 to the
    /// loop's counter, which must be below the array's count, so that the elements left start after this one.
    case nextElement(RemainingElements)

    /// Lends `visit` each operand in turn, in the order the operation evaluates them. A call argument that passes an
    /// access, rather than a value, isn't an operand, and nor is an element that the operation itself takes.
    func forEachOperand(_ visit: borrowing (Operand) -> Void) {
        switch self {
        case .operand(let operand),
            .unary(_, let operand),
            .filledArray(let operand, _),
            .index(let operand, _):
            visit(operand)
        case .binary(_, let left, let right):
            visit(left)
            visit(right)
        case .call(_, let arguments):
            for case .operand(let operand) in arguments {
                visit(operand)
            }
        case .array(let elements, _):
            for element in elements {
                visit(element)
            }
        case .nextElement:
            break
        }
    }

    /// Lends `visit` each access a call passes in turn, in the order of its arguments; none for any other operation.
    func forEachAccess(_ visit: borrowing (AccessID) -> Void) {
        guard case .call(_, let arguments) = self else {
            return
        }
        for case .access(let access) in arguments {
            visit(access)
        }
    }

    /// Lends `visit` what taking a loop's next element does, which the source writes at `range`; nothing for any other
    /// operation. It finds the element, moves it out, and stores the index after it in the loop's counter.
    func forEachTakingEffect(at range: borrowing SourceLocation, _ visit: borrowing (Effect) -> Void) {
        guard case .nextElement(let elements) = self else {
            return
        }
        elements.next.forEachFindingRead(at: copy range, visit)
        visit(.moveNext(elements.next, at: copy range))
        visit(.store(Destination(Place(root: .local(elements.counter)), at: copy range)))
    }
}
