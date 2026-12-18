/// A subject and the arms tested against it in order. Only the fallback arm has no patterns.
public struct WhenExpr: Sendable {
    /// The patterns of one arm, its optional guard and the block they select.
    public struct Arm: Sendable {
        public let patterns: [Expr]
        public let condition: Expr?
        public let body: Block
    }

    public let subject: Expr
    public let arms: [Arm]
    let levels: Int

    var children: [SyntaxChild] {
        var result: [SyntaxChild] = [.expression(subject)]
        for arm in arms {
            result += arm.patterns.map(SyntaxChild.expression)
            if let condition = arm.condition { result.append(.expression(condition)) }
            result.append(.block(arm.body))
        }
        return result
    }
}
