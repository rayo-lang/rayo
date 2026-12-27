import RayoCheckedModule
import RayoSource

/// A place that the source writes on its own, such as `boss` or `e.stats`, checked on its own: the place, the type of
/// the value it holds, and where the source writes it. It waits for its position, which decides whether it copies the
/// place's value, moves it out, lends the place or borrows it.
struct BarePlace {
    var place: CheckedPlace
    /// The type of the value the place holds.
    var placeType: RayoType
    /// Where the source writes the place.
    var range: SourceLocation

    /// The place as the value of a position that makes `use` of it. A position that moves the value out of the place
    /// does what a `consume` written before it would.
    func expression(as use: PlaceUse) -> CheckedExpr {
        let kind: CheckedExprKind = if use == .move {
            .consume(place)
        } else {
            .place(place, use)
        }
        return CheckedExpr(kind: kind, type: placeType, range: range)
    }
}

extension BarePlace: WaitingValue {
    /// The type of the place's value, whatever the position.
    var type: RayoType? { placeType }

    var defaultType: RayoType? { placeType }

    func fits(_ type: RayoType, in declarations: Declarations) -> Bool {
        TypeFit.fits(placeType, type)
    }

    /// The place as `position` takes it, since its type is its own wherever it stands.
    func settled(toward type: RayoType?, at position: Position, by expressions: ExpressionChecker) -> CheckedExpr? {
        expressions.given(self, to: position)
    }

    /// The place as the position `expected` names takes it, where the place fits there. Elsewhere its value is read
    /// and widened where the position takes a value, and it is reported as a mismatch where it doesn't.
    func settled(expecting expected: Expectation, by expressions: ExpressionChecker) -> CheckedExpr? {
        if TypeFit.placeFits(placeType, expected.type) { return expressions.given(self, to: expected.position) }

        guard expected.position.takesAnyValue else {
            expressions.reportMismatch(of: placeType, at: range, expected, isPlace: true)
            return nil
        }
        return expressions.given(self, to: .operand).flatMap { expressions.fitted($0, to: expected) }
    }

    /// Reports nothing: the place was checked as the source wrote it.
    func reportErrors(by expressions: ExpressionChecker) {}
}
