/// An operator that computes a value from one operand, whose type says how it computes it.
public enum IRUnaryOperator: Hashable, Sendable {
    /// Negation of a signed integer, which panics on overflow where the build checks it, and wraps where it doesn't.
    case negate
    case not
}
