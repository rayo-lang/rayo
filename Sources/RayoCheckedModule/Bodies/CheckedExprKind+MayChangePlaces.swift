extension CheckedExprKind {
    /// Whether evaluating an expression of this kind may change a place that code around it reads, worked out from
    /// its parts' own answers. Any statement may assign, so a block or a branch that runs one may change places, and
    /// so may a match, whose arms declare names as statements do.
    var mayChangePlaces: Bool {
        switch self {
        case .integerLiteral, .floatLiteral, .boolLiteral:
            false
        case .place(let place, let use):
            use == .move || use == .lendForChange || place.mayChangePlaces
        case .copy(let place),
            .arrayCount(let place, _, _),
            .discriminant(let place):
            place.mayChangePlaces
        case .consume:
            true
        case .unary(_, let operand),
            .filledArray(let operand):
            operand.mayChangePlaces
        case .binary(_, let left, let right),
            .shortCircuit(_, let left, let right):
            left.mayChangePlaces || right.mayChangePlaces
        case .call(_, let arguments, let pointers):
            pointers.mayChangePointees || arguments.contains(where: \.mayChangePlaces)
        case .if(let condition, let then, let otherwise):
            condition.mayChangePlaces || then.mayChangePlaces || otherwise.mayChangePlaces
        case .match:
            true
        case .block(let statements, let value):
            !statements.isEmpty || value?.mayChangePlaces == true
        case .arrayLiteral(let elements):
            elements.contains(where: \.mayChangePlaces)
        }
    }
}
