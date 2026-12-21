import RayoCheckedModule
import RayoSource

/// An argument of a call whose value was checked on its own before the call chose what it reaches: its label, its
/// value, and where the source writes both. An implicit member's arguments are checked so, since the member is known
/// only once the member's position gives its type, and so is `ptr(to:)`'s, whose type picks its signatures.
struct PrecheckedArgument: CallArgument {
    var label: String?
    var value: CheckedValue
    var location: SourceLocation

    func checked(expecting expected: Expectation, by expressions: ExpressionChecker) -> CheckedExpr? {
        expressions.settled(value, expecting: expected)
    }

    /// The value, which was checked on its own already.
    func uncheckedValue(by _: ExpressionChecker) -> CheckedValue? {
        value
    }

    func reportErrors(by expressions: ExpressionChecker) {
        expressions.reportSettlingErrors(of: [value])
    }
}
