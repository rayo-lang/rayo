import RayoCheckedProgram

/// The types an IR operator takes its operands of.
public enum OperandKind: Hashable, Sendable, CustomStringConvertible {
    /// Any integer type.
    case integer
    /// Any scalar type: an integer type or Bool.
    case scalar
    /// Bool alone.
    case bool

    /// Whether an operator of this kind takes an operand of `type`.
    public func takes(_ type: RayoType) -> Bool {
        switch self {
        case .integer: type.isInteger
        case .scalar: if case .scalar = type { true } else { false }
        case .bool: type == .bool
        }
    }

    /// The kind as a violation names what an operator takes, such as `an integer`.
    public var description: String {
        switch self {
        case .integer: "an integer"
        case .scalar: "a scalar"
        case .bool: "Bool"
        }
    }
}
