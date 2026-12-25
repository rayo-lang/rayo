/// What a unary operator does to its operand, in the checked program and in the IR.
public enum CheckedUnaryOperator: Hashable, Sendable {
    /// Negates a signed integer, which panics on overflow where the build checks it, and wraps where it doesn't, or
    /// flips the sign of a float, a zero's too.
    case negate
    /// Negates a Bool.
    case not
}
