import RayoSyntax

extension Expr {
    /// Initializers and patterns accept integer literals with an optional unary minus.
    var isIntegerLiteral: Bool {
        switch unparenthesized.kind {
        case .intLiteral:
            true
        case .unary(.negate, let operand):
            if case .intLiteral = operand.unparenthesized.kind {
                true
            } else {
                false
            }
        default:
            false
        }
    }
}
