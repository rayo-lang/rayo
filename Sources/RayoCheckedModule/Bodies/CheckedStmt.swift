import RayoSource

public enum CheckedStmt: Sendable {
    /// Computes the value and drops it.
    case expression(CheckedExpr)
    /// A declaration of the local, which the source names at the range. It gives the new local its first value, or
    /// leaves it without one until it is assigned.
    case binding(LocalID, at: SourceLocation, CheckedExpr?)
    case assign(CheckedPlace, CheckedExpr)
    case compoundAssign(CheckedPlace, ArithmeticOperator, CheckedExpr)
    /// Runs the body for as long as the condition holds. Where the condition always holds, the loop never ends by
    /// testing it, so only a `break` leaves the loop.
    case whileStmt(condition: CheckedExpr, alwaysHolds: Bool, body: [CheckedStmt])
    case forStmt(CheckedForLoop)
    /// Runs the statements in a scope of their own, which ends after the last of them: those of an `unsafe` block, or
    /// of the branch that a `static if` takes. The locals they declare belong to that scope.
    case scope([CheckedStmt])
    /// Runs the statements of the branch that this target takes, none where it takes none, in a scope of their own. The
    /// runs on other targets do what `elsewhere` says in their place, so a value that one of them reads counts as read.
    case staticIf(taken: [CheckedStmt], elsewhere: OtherTargetRuns)
    /// Marks where a run on another target may leave the function or a loop's pass, in code that only it compiles. A
    /// value here counts as read where the code after that jump reads it. The mark does nothing when it runs.
    case otherTargetExit(OtherTargetExit)
    case breakStmt
    case continueStmt
    /// Evaluates the value, when there is one, and leaves the function with it as the result.
    case returnStmt(CheckedExpr?)
}
