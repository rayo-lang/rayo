import RayoCheckedProgram

extension IRUnaryOperator {
    /// The IR operator that the checked `op` lowers to.
    init(_ op: CheckedUnaryOperator) {
        self = switch op {
        case .negate: .negate
        case .not: .not
        }
    }
}
