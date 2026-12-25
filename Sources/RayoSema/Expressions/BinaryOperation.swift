import RayoCheckedModule
import RayoSyntax

/// What an operator that the source writes between two expressions does with them.
enum BinaryOperation {
    /// Evaluates both, and computes a value from theirs.
    case computed(CheckedBinaryOperator)
    /// Evaluates the right one only where the left one doesn't decide the value.
    case shortCircuit(ShortCircuitOperator)

    /// What the source's `op` does.
    init(_ op: consuming BinaryOperator) {
        self = switch op {
        case .add:
            .computed(.arithmetic(.add))
        case .subtract:
            .computed(.arithmetic(.subtract))
        case .multiply:
            .computed(.arithmetic(.multiply))
        case .divide:
            .computed(.arithmetic(.divide))
        case .remainder:
            .computed(.arithmetic(.remainder))
        case .equal:
            .computed(.comparison(.equal))
        case .notEqual:
            .computed(.comparison(.notEqual))
        case .less:
            .computed(.comparison(.less))
        case .lessEqual:
            .computed(.comparison(.lessEqual))
        case .greater:
            .computed(.comparison(.greater))
        case .greaterEqual:
            .computed(.comparison(.greaterEqual))
        case .and:
            .shortCircuit(.and)
        case .or:
            .shortCircuit(.or)
        }
    }
}

extension AssignOperator {
    /// The operator that a compound assignment applies, or nil for `=`.
    var arithmetic: ArithmeticOperator? {
        switch self {
        case .assign:
            nil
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
        }
    }
}

extension ArithmeticOperator {
    /// The operator as the source writes it between two operands.
    var spelling: String {
        let op: BinaryOperator = switch self {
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
        }
        return op.rawValue
    }
}
