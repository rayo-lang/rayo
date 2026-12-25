/// What a unary operator does to its operand, in the checked program and in the IR.
public enum CheckedUnaryOperator: Hashable, Sendable {
    /// Negates a signed integer, which panics on overflow where the build checks it, and wraps where it doesn't.
    case negate
    /// Negates a Bool.
    case not
}
