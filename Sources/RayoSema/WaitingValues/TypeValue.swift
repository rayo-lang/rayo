import RayoCheckedModule
import RayoSyntax

/// A type that the source passes as a call's argument, such as `UInt8.self`. Only the function that the call reaches
/// says whether it takes a type, so the argument waits for it, and a call that reaches none reports nothing about it.
struct TypeValue {
    /// The argument's value, as the source writes it.
    let expression: Expr

    /// Reports the type, where a function takes a value in its place.
    func report(by expressions: borrowing ExpressionChecker) {
        _ = expressions.value(of: expression)
    }
}

extension TypeValue: WaitingForm {
    /// None: a type is no value.
    var type: RayoType? { nil }

    var defaultType: RayoType? { nil }

    /// True, so that the type leaves the choice among overloads to the call's other arguments, and the error is about
    /// the type.
    func fits(_ type: borrowing RayoType, in declarations: borrowing Declarations) -> Bool { true }

    /// Nil after reporting the type, since every position takes a value.
    func settled(
        toward type: borrowing RayoType?,
        at position: borrowing Position,
        by expressions: borrowing ExpressionChecker,
    ) -> CheckedExpr? {
        report(by: expressions)
        return nil
    }

    /// Nil after reporting the type, since every position takes a value.
    func settled(
        expecting expected: borrowing Expectation,
        by expressions: borrowing ExpressionChecker,
    ) -> CheckedExpr? {
        report(by: expressions)
        return nil
    }

    /// Reports nothing: the call that passes the type reaches no function, which might have taken it.
    func reportErrors(by expressions: borrowing ExpressionChecker) {}
}
