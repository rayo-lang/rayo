/// A `when` expression evaluates its subject once and tests its arms in source order.
public struct WhenExpr: Sendable {
    /// One alternative in a `when` expression.
    public struct Arm: Sendable {
        /// Any of these patterns can select the arm. Only `else` has an empty list.
        public let patterns: [Expr]
        /// The optional `where` guard can read names bound by the matching pattern.
        public let condition: Expr?
        /// The block that runs if the arm is selected.
        public let body: Block
    }

    public let subject: Expr
    public let arms: [Arm]
    let levels: Int

    /// A syntax walk visits every arm, including those that would be skipped at runtime.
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
