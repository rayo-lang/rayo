import RayoCheckedModule

/// A value checked on its own that waits for the position it stands in: an untyped value, an array literal or an
/// implicit member, whose type the position settles, a place written bare, which the position decides what to do with,
/// a `&` or a `mutable` of a place, which only some positions take, or an `if` whose branches end in such values.
protocol WaitingValue {
    /// The type a part of the value fixes, whatever position it stands in, such as the type of an `if`'s typed
    /// branch; nil where only its position can give it one.
    var type: RayoType? { get }

    /// The type the value settles to where its position gives none, or nil where it can't settle to any then, as
    /// `[]` can't.
    var defaultType: RayoType? { get }

    /// The fewest levels of nested arrays and pointers that any type the value settles to has.
    var typeLevels: Int { get }

    /// Whether the value fits `type`, as a call asks when it picks among overloads: it can settle to `type`, and
    /// `type` takes the value of a number literal that stands outside arithmetic: an integer type holds it, and a
    /// floating-point type doesn't round it to infinity. `declarations` gives the members an implicit member names.
    func fits(_ type: RayoType, in declarations: Declarations) -> Bool

    /// Whether the value names a member of an enum that failed to parse, where it stands for a value of `type`, so
    /// nothing says whether it fits. The value fits then, so its use reports nothing more.
    func namesFailedMember(in type: borrowing RayoType, among declarations: borrowing Declarations) -> Bool

    /// Whether settling the value to `type` gives a value of that type. A literal in it that `type` can't hold is
    /// reported as it settles, so the value can settle to a type it doesn't fit.
    func canSettle(to type: RayoType, in declarations: Declarations) -> Bool

    /// Whether the source writes the value as a `&` of a place.
    var lendsPlace: Bool { get }

    /// Whether the value, or any branch of it that runs to its end, is written as a `&` of a place.
    var mayLendPlace: Bool { get }

    /// Whether the source writes the value as a `mutable` of a place.
    var lendsForChange: Bool { get }

    /// Settles the value toward `type` where it stands in `position`: to `type` where it can, and otherwise as it
    /// would where its position gives no type. Reports what keeps it from settling, and what the position can't take
    /// of it as the source writes it, and returns nil where either fails it. An error that still leaves the value a
    /// meaning, such as a literal that `type` can't hold, is reported, and the value settles all the same.
    func settled(toward type: RayoType?, at position: Position, by expressions: ExpressionChecker) -> CheckedExpr?

    /// Settles the value to the type `expected` names, reporting each part of it that can't take that type with the
    /// error `expected` gives, and what its position can't take of it.
    func settled(expecting expected: Expectation, by expressions: ExpressionChecker) -> CheckedExpr?

    /// Reports the errors the value's parts give on their own, where the expression that holds it fails for another
    /// reason and so never settles it.
    func reportErrors(by expressions: ExpressionChecker)
}

extension WaitingValue {
    /// A value has the levels of the type it fixes, or else of the one it settles to where its position gives none,
    /// unless it says otherwise, as one that holds array literals does.
    var typeLevels: Int { (type ?? defaultType)?.typeLevels ?? 0 }

    /// A value can settle to just the types it fits, unless it says otherwise, as one a literal's value keeps from
    /// fitting does.
    func canSettle(to type: RayoType, in declarations: Declarations) -> Bool {
        fits(type, in: declarations)
    }

    /// Only an implicit member, or a value that holds one, names a member without its type.
    func namesFailedMember(in type: borrowing RayoType, among declarations: borrowing Declarations) -> Bool { false }

    /// No value but a `&` of a place, or an `if` whose branches end in one, is written as a `&`.
    var lendsPlace: Bool { false }

    var mayLendPlace: Bool { lendsPlace }

    /// No value but a `mutable` of a place, or an `if` whose branches end in one, is written as a `mutable`.
    var lendsForChange: Bool { false }

    /// Reports the errors that settling the value reports where its position gives no type and only reads it.
    func reportErrors(by expressions: ExpressionChecker) {
        _ = settled(toward: nil, at: .operand, by: expressions)
    }
}
