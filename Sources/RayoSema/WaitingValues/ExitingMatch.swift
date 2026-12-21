import RayoCheckedModule
import RayoSource

/// A match whose arms all leave the surrounding code. Its statements run without producing a result.
struct ExitingMatch: TypeWaitingValue {
    let statements: [CheckedStmt]
    let range: SourceLocation

    var type: RayoType? { nil }
    var defaultType: RayoType? { nil }

    func fits(_ type: borrowing RayoType, in declarations: borrowing Declarations) -> Bool { true }

    func settled(toward type: consuming RayoType?, by expressions: borrowing ExpressionChecker) -> CheckedExpr? {
        guard let type else {
            expressions.module.errors.report(.matchLeavesEveryArm, at: range)
            return nil
        }
        return CheckedExpr(kind: .block(statements: statements, value: nil), type: consume type, range: range)
    }
}
