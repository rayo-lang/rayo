import RayoSource

public enum CheckedStmt: Sendable {
    /// Computes the value and drops it.
    case expression(CheckedExpr)
    /// A declaration of the local, which the source names at the range. It gives the new local its first value, or
    /// leaves it without one until it is assigned.
    case binding(LocalID, at: SourceLocation, CheckedExpr?)
    /// Keep a match subject borrowed on every path out of its guard, including early exits.
    case guardScope(subject: CheckedPlace, statements: [CheckedStmt])
    case assign(CheckedPlace, CheckedExpr)
    case compoundAssign(CheckedPlace, CheckedBinaryOperator, CheckedExpr)
    /// Runs the body for as long as the condition holds. Where the condition always holds, the loop never ends by
    /// testing it, so only a `break` leaves the loop.
    case whileStmt(condition: CheckedExpr, alwaysHolds: Bool, body: [CheckedStmt])
    /// Marks the locals whose values here another target may read, where code only it compiles runs in place of this
    /// target's, so those values count as read. It does nothing when it runs.
    case otherTargetReads([LocalID])
    case breakStmt
    case continueStmt
    /// Evaluates the value, when there is one, and leaves the function with it as the result.
    case returnStmt(CheckedExpr?)
}
