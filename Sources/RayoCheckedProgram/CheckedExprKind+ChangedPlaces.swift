extension CheckedExprKind {
    /// Whether evaluating an expression of this kind may change a place that code around it reads, worked out from
    /// its parts' own answers. Any statement may assign, so a block or a branch that runs one may change places.
    var mayChangePlaces: Bool {
        switch self {
        case .integerLiteral, .boolLiteral:
            false
        case .place(let place, let use):
            use == .move || use == .lendForChange || place.mayChangePlaces
        case .copy(let place), .arrayCount(let place, _):
            place.mayChangePlaces
        case .consume:
            true
        case .unary(_, let operand), .filledArray(let operand):
            operand.mayChangePlaces
        case .binary(_, let left, let right):
            left.mayChangePlaces || right.mayChangePlaces
        case .call(_, let arguments, let mayChangePointees):
            mayChangePointees || arguments.contains(where: \.mayChangePlaces)
        case .if(let condition, let then, let otherwise):
            condition.mayChangePlaces || then.mayChangePlaces || otherwise.mayChangePlaces
        case .block(let statements, let value):
            !statements.isEmpty || value.mayChangePlaces
        case .arrayLiteral(let elements):
            elements.contains(where: \.mayChangePlaces)
        }
    }
}

extension CheckedBranch {
    /// Whether running the branch may change a place: it runs a statement, or its value may.
    var mayChangePlaces: Bool {
        !statements.isEmpty || value?.mayChangePlaces == true
    }
}

extension CheckedPlace {
    /// Whether naming the place may change a place: its root's value, the pointer it lies at, or an index in it may.
    var mayChangePlaces: Bool {
        switch root {
        case .temporary(let value), .pointee(let value, _): if value.mayChangePlaces { return true }
        case .local: break
        }
        return steps.contains { step in
            if case .element(let index, _, _) = step { index.mayChangePlaces } else { false }
        }
    }
}

extension CheckedArgument {
    /// Whether passing the argument may change a place: a place lent for change does, and a value may.
    public var mayChangePlaces: Bool {
        switch self {
        case .mutable: true
        case .borrowed(let value), .owned(let value): value.mayChangePlaces
        }
    }
}
