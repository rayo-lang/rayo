import RayoCheckedModule
import RayoSource

/// An argument of a call. Its value is checked on its own, before the call chooses the parameter that takes it.
struct CallArgument {
    /// The label the argument is written with, or nil where it is written with none.
    var label: String?
    /// Where the source writes the argument, its label included.
    var location: SourceLocation
    /// The value, or nil where checking it reported a mistake. An untyped value stays so until a parameter settles it.
    var value: CheckedValue?

    /// The value settled to the type that `expected` names, or nil where it failed or can't take the type.
    func settled(
        expecting expected: borrowing Expectation,
        by expressions: borrowing ExpressionChecker,
    ) -> CheckedExpr? {
        // A value that failed was reported.
        guard let value else {
            return nil
        }
        return expressions.settled(value, expecting: expected)
    }
}
