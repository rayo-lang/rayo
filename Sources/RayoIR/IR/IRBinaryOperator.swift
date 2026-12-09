import RayoCheckedProgram

/// An operator that computes a value from two operands of one type, whose type says how it computes, such as whether
/// it orders them as signed. Arithmetic panics on overflow where the build checks it, and wraps where it doesn't.
public enum IRBinaryOperator: Hashable, Sendable {
    case add
    case subtract
    case multiply
    /// Division, which panics when the divisor is zero.
    case divide
    /// The remainder of a division, which takes the dividend's sign, and panics when the divisor is zero. No
    /// remainder overflows: every remainder by -1 is 0.
    case remainder
    case equal, notEqual, less, lessEqual, greater, greaterEqual

    /// The type of the value the operator gives on operands of `type`.
    public func resultType(on type: RayoType) -> RayoType {
        switch self {
        case .add, .subtract, .multiply, .divide, .remainder: type
        case .equal, .notEqual, .less, .lessEqual, .greater, .greaterEqual: .bool
        }
    }
}
