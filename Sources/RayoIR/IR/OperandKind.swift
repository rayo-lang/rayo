import RayoCheckedProgram

/// The types an IR operator takes its operands of.
public enum OperandKind: Hashable, Sendable, CustomStringConvertible {
    /// Any integer type.
    case integer
    /// Any type whose values compare: an integer type, Bool or a pointer type.
    case comparable
    /// Bool alone.
    case bool

    /// Whether an operator of this kind takes an operand of `type`.
    public func takes(_ type: RayoType) -> Bool {
        switch self {
        case .integer: type.isInteger
        case .comparable:
            switch type {
            case .scalar, .pointer: true
            case .void, .named, .array: false
            }
        case .bool: type == .bool
        }
    }

    /// The kind as a violation names what an operator takes, such as `an integer`.
    public var description: String {
        switch self {
        case .integer: "an integer"
        case .comparable: "a scalar or a pointer"
        case .bool: "Bool"
        }
    }
}
