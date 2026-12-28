import RayoCheckedModule
import RayoDiagnostics

/// A call of a function that writes no result type and whose body only destroys a place, so it returns Void. The
/// function's author may have meant to return the value, so the call waits for its position, to say so where that uses
/// the result.
struct MissingResult {
    /// The call, which gives Void.
    let call: CheckedExpr
    /// The function's name, without its parameters.
    let function: String
    /// The place that the function destroys, as its body writes it.
    let place: String

    /// Reports the call, whose result code uses.
    func report(by expressions: borrowing ExpressionChecker) {
        expressions.errors.report(.resultOfDroppingBody(name: function, place: place), at: call.range)
    }
}

extension MissingResult: WaitingForm {
    /// None, so the call gives no value beside it a type that the function's author may not have meant.
    var type: RayoType? { nil }

    var defaultType: RayoType? { nil }

    /// Whether `type` takes Void, which the call gives.
    func fits(_ type: borrowing RayoType, in declarations: borrowing Declarations) -> Bool {
        TypeFit.fits(call.type, type)
    }

    /// The call, where `position` takes a Void value as it stands, and otherwise nil after reporting it.
    func settled(
        toward type: borrowing RayoType?,
        at position: borrowing Position,
        by expressions: borrowing ExpressionChecker,
    ) -> CheckedExpr? {
        guard position.takesVoid else {
            report(by: expressions)
            return nil
        }
        return call
    }

    func settled(
        expecting expected: borrowing Expectation,
        by expressions: borrowing ExpressionChecker,
    ) -> CheckedExpr? {
        guard expected.position.takesVoid, TypeFit.fits(call.type, expected.type) else {
            report(by: expressions)
            return nil
        }
        return call
    }

    /// Reports nothing: only a use of the result is a mistake, and the expression that holds it failed.
    func reportErrors(by expressions: borrowing ExpressionChecker) {}
}
