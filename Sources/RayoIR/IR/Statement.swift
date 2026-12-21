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
    /// a `ref let`'s value does on the access to the place it borrows.
    case depend(Place, on: AccessID)
    /// Marks the local as one whose value here another target may read, where code only it compiles runs in place of
    /// this target's, so the value counts as read. It does nothing when it runs.
    case otherTargetRead(LocalID)
}

/// The operation a statement makes its value with, from its operands.
public enum Rvalue: Equatable, Sendable {
    /// The operand's value as it is, with no operation applied: a constant, or the value read or moved out of a
    /// place.
    case operand(Operand)
    /// The integer identifying the active case. Its payload remains untouched.
    case discriminant(Place, at: SourceLocation)
    /// An operator applied to one operand, such as negation.
    case unary(IRUnaryOperator, Operand)
    /// An operator applied to two operands, such as addition or a comparison.
    case binary(IRBinaryOperator, Operand, Operand)
    /// A call of a function, whose value is the function's result.
    case call(Callee, arguments: [CallArgument])
    /// An array of the operands' values, in order, each of the element type, which the array takes as its own.
    case array([Operand], of: RayoType)
    /// An array of `count` copies of the operand's value, each an element, which the operand keeps.
    case filledArray(Operand, count: Int)
    /// The operand's value, a UInt, as an index into an array of `count` elements, which panics with `index out of
    /// range` where the value is `count` or more.
    case index(Operand, below: Int)

    /// Lends `visit` each operand in turn, in the order the operation evaluates them. A call argument that passes an
    /// access, rather than a value, isn't an operand.
    func forEachOperand(_ visit: borrowing (Operand) -> Void) {
        switch self {
        case .discriminant(let subject, let site):
            visit(.read(subject.appending(.discriminant), at: site))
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
}
