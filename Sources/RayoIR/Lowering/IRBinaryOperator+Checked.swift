import RayoCheckedProgram

extension IRBinaryOperator {
    /// The IR operator that the checked `op` lowers to. `op` is neither `&&` nor `||`, which lower to branches.
    init(_ op: CheckedBinaryOperator) {
        self = switch op {
        case .add: .add
        case .subtract: .subtract
        case .multiply: .multiply
        case .divide: .divide
        case .remainder: .remainder
        case .equal: .equal
        case .notEqual: .notEqual
        case .less: .less
        case .lessEqual: .lessEqual
        case .greater: .greater
        case .greaterEqual: .greaterEqual
        case .and: preconditionFailure("'&&' lowers to branches")
        case .or: preconditionFailure("'||' lowers to branches")
        }
    }
}
