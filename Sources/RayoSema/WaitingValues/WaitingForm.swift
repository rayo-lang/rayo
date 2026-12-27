import RayoCheckedModule

/// What a form of `WaitingValue` answers for itself. No requirement has a default here, so a new form says what it does
/// in each.
protocol WaitingForm {
    /// The type a part of the value fixes, whatever position it stands in, such as the type of an `if`'s typed
    /// branch; nil where only its position can give it one.
    var type: RayoType? { get }

    /// The type the value settles to where its position gives none, or nil where it can't settle to any then, as
    /// `[]` can't.
    var defaultType: RayoType? { get }

    /// Whether the value fits `type`, as a call asks when it picks among overloads: it can settle to `type`, and
    /// `type` takes the value of a number literal that stands outside arithmetic: an integer type holds it, and a
    /// floating-point type doesn't round it to infinity. `declarations` gives the members an implicit member names.
    func fits(_ type: borrowing RayoType, in declarations: borrowing Declarations) -> Bool

    /// Settles the value toward `type` where it stands in `position`: to `type` where it can, and otherwise as it
    /// would where its position gives no type. Reports what keeps it from settling, and what the position can't take
    /// of it as the source writes it, and returns nil where either fails it. An error that still leaves the value a
    /// meaning, such as a literal that `type` can't hold, is reported, and the value settles all the same.
    func settled(
        toward type: borrowing RayoType?,
        at position: borrowing Position,
        by expressions: borrowing ExpressionChecker,
    ) -> CheckedExpr?

    /// Settles the value to the type `expected` names, reporting each part of it that can't take that type with the
    /// error `expected` gives, and what its position can't take of it.
    func settled(
        expecting expected: borrowing Expectation,
        by expressions: borrowing ExpressionChecker,
    ) -> CheckedExpr?

    /// Reports the errors the value's parts give on their own, where the expression that holds it fails for another
    /// reason and so never settles it.
    func reportErrors(by expressions: borrowing ExpressionChecker)
}
