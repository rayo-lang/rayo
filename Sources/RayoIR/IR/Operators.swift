import RayoCheckedModule

/// Arithmetic and comparisons on two operands of the same type. Short-circuit operators lower to branches.
public enum IRBinaryOperator: Hashable, Sendable {
    case add
    case subtract
    case multiply
    /// Division, which panics when the divisor is zero.
    case divide
    /// The remainder of a division, which takes the dividend's sign, and panics when the divisor is zero. No
    /// remainder overflows: every remainder by -1 is 0.
    case remainder

    case equal
    case notEqual
    case less
    case lessEqual
    case greater
    case greaterEqual
}

extension IRBinaryOperator {
    /// The IR operator that the checked `op` lowers to. `op` is neither `&&` nor `||`, which lower to branches.
    init(_ op: borrowing CheckedBinaryOperator) {
        self = switch op {
        case .add:
            .add
        case .subtract:
            .subtract
        case .multiply:
            .multiply
        case .divide:
            .divide
        case .remainder:
            .remainder
        case .equal:
            .equal
        case .notEqual:
            .notEqual
        case .less:
            .less
        case .lessEqual:
            .lessEqual
        case .greater:
            .greater
        case .greaterEqual:
            .greaterEqual
        case .and:
            preconditionFailure("'&&' lowers to branches")
        case .or:
            preconditionFailure("'||' lowers to branches")
        }
    }
}

/// An operator that computes a value from one operand, whose type says how it computes it.
public enum IRUnaryOperator: Hashable, Sendable {
    /// Negation of a signed integer, which panics on overflow where the build checks it, and wraps where it doesn't.
    case negate
    case not
}

extension IRUnaryOperator {
    /// The IR operator that the checked `op` lowers to.
    init(_ op: borrowing CheckedUnaryOperator) {
        self = switch op {
        case .negate:
            .negate
        case .not:
            .not
        }
    }
}
