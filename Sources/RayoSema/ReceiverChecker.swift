import RayoCheckedProgram

/// Checks the receiver of a method's call: the place the call is made on, which the method takes as it takes `self`.
/// A plain method borrows it, a `mutating` one borrows it for change, and a `consuming` one takes its value.
struct ReceiverChecker {
    let expressions: ExpressionChecker

    /// What the call passes for `receiver` to a method that takes `self` as `convention`, or nil after reporting a
    /// receiver it can't take so: a place that can't change, for a `mutating` method, and a part of a temporary.
    func argument(passing receiver: TypedPlace, as convention: ParameterConvention) -> CheckedArgument? {
        let (place, type) = receiver
        // A temporary is a receiver whole alone: a part of one is no place a method reaches. A `mutating` call on one
        // is left to the changeability check below, whose error says why changing a temporary does nothing.
        if place.liesInTemporary, !place.steps.isEmpty, convention != .mutable {
            expressions.file.errors.report(.temporaryPartReceiver, at: place.range)
            return nil
        }

        switch convention {
        // A plain method borrows the place, which may be a temporary that ends with the statement.
        case .borrowed:
            return .borrowed(CheckedExpr(kind: .place(place, .lend), type: type, range: place.range))

        // A `mutating` method changes the place where it is, so the place must be changeable.
        case .mutable:
            let rules = MutablyLentPlaceRules(expressions: expressions, isLentForAddress: false)
            if let (refusal, range) = rules.refusal(toLend: receiver) {
                expressions.file.errors.report(refusal, at: range)
                return nil
            }
            return .mutable(place)

        // A `consuming` method takes the value: a temporary's whole, or one moved out of the place, which the
        // ownership checks refuse where the place can't be moved from.
        case .owned:
            if place.steps.isEmpty, case .temporary(let value) = place.root { return .owned(value) }
            return .owned(CheckedExpr(kind: .consume(place), type: type, range: place.range))
        }
    }
}
