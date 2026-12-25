/// An operator that computes a value from both its operands, which have one type, in the checked program and in the IR.
public enum CheckedBinaryOperator: Hashable, Sendable, CustomStringConvertible {
    /// Gives a value of the operands' type.
    case arithmetic(ArithmeticOperator)
    /// Gives a Bool.
    case comparison(ComparisonOperator)

    /// The operator as the printed program names it, such as `add`.
    public var description: String {
        switch self {
        case .arithmetic(let op):
            "\(op)"
        case .comparison(let op):
            "\(op)"
        }
    }
}

/// Arithmetic on two numbers of one type. On integers it panics on overflow where the build checks it, and wraps where
/// it doesn't. On floats each operator is one IEEE 754 operation, which never panics.
public enum ArithmeticOperator: Hashable, Sendable {
    case add
    case subtract
    case multiply
    /// Division. One of integers panics when the divisor is zero, and one of floats gives an infinity or a NaN.
    case divide
    /// The remainder of a division of integers, which takes the dividend's sign, and panics when the divisor is zero.
    /// No remainder overflows: every remainder by -1 is 0. Floats have none.
    case remainder
}

/// A comparison of two values of one type. With a NaN only `notEqual` holds.
public enum ComparisonOperator: Hashable, Sendable {
    case equal
    case notEqual

    case less
    case lessEqual
    case greater
    case greaterEqual
}

/// An operator on two Bools that evaluates its right operand only where the left one doesn't decide the value.
public enum ShortCircuitOperator: Hashable, Sendable {
    /// `&&`, which a false left operand decides.
    case and
    /// `||`, which a true left operand decides.
    case or
}
