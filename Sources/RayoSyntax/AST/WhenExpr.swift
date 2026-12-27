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
    /// The arms that parsed.
    public let arms: [Arm]
    /// Whether an arm failed to parse, which leaves unknown what it would have matched.
    public let hasFailedArm: Bool
    let levels: Int

    /// A syntax walk visits every arm, including those that would be skipped at runtime.
    var children: [SyntaxChild] {
        // Each arm contributes at least its body, even when it has no patterns.
        var result: [SyntaxChild] = []
        result.reserveCapacity(1 + arms.count)
        result.append(.expression(subject))

        for arm in arms {
            for pattern in arm.patterns {
                result.append(.expression(pattern))
            }
            if let condition = arm.condition {
                result.append(.expression(condition))
            }
            result.append(.block(arm.body))
        }
        return consume result
    }
}
