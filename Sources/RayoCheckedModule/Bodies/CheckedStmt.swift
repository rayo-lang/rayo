import RayoSource

public enum CheckedStmt: Sendable {
    /// Computes the value and drops it.
    case expression(CheckedExpr)
    /// A declaration of the local, which the source names at the range. It gives the new local its first value, or
    /// leaves it without one until it is assigned.
    case binding(LocalID, at: SourceLocation, CheckedExpr?)
    case assign(CheckedPlace, CheckedExpr)
    /// Gives the `self` of an initializer, which the place is, the value that the initializer makes. No path may reach
    /// a second one.
    case makeSelf(CheckedPlace, CheckedExpr)
    case compoundAssign(CheckedPlace, ArithmeticOperator, CheckedExpr)
    /// Runs the body for as long as the condition holds. Where the condition always holds, the loop never ends by
    /// testing it, so only a `break` leaves the loop.
    case whileStmt(condition: CheckedExpr, alwaysHolds: Bool, body: [CheckedStmt])
    case forStmt(CheckedForLoop)
    /// Runs the statements in a scope of their own, which ends after the last of them: those of an `unsafe` block, or
    /// of the branch that a `static if` takes. The locals they declare belong to that scope.
    case scope([CheckedStmt])
    case breakStmt
    case continueStmt
    /// Evaluates the value, when there is one, and leaves the function with it as the result.
    case returnStmt(CheckedExpr?)
}
