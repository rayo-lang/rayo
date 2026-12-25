import RayoSyntax

extension Expr {
    /// The kinds of number that the source writes as a literal.
    enum NumberLiteral {
        case integer
        case float
    }

    /// The kind of number literal that the expression is, with an optional unary minus, or nil where it is none.
    var numberLiteral: NumberLiteral? {
        // A minus belongs to the literal after it.
        let literal = if case .unary(.negate, let operand) = unparenthesized.kind {
            operand.unparenthesized
        } else {
            unparenthesized
        }

        // Tell the two kinds apart.
        return switch literal.kind {
        case .intLiteral:
            .integer
        case .floatLiteral:
            .float
        default:
            nil
        }
    }
}
