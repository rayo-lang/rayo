import RayoCheckedModule
import RayoDiagnostics
import RayoSource
import RayoSyntax

/// Checks assignments and compound assignments: what they assign, and the value they give it.
struct AssignmentChecker {
    let expressions: ExpressionChecker

    /// Checks an assignment, or a compound assignment such as `+=`. The value is checked even when the target can't
    /// be assigned, so mistakes in it are still reported.
    func assign(
        _ valueExpr: borrowing Expr,
        op: borrowing AssignOperator,
        to target: borrowing Expr,
        in range: consuming SourceLocation,
    ) -> CheckedStmt? {
        // Check both sides, so each one's errors are reported.
        let current = changedPlace(target)
        let value = checkAssigned(valueExpr, by: op, to: current?.type)
        guard let current, let value else {
            return nil
        }

        // Store the value, or what the operator makes of it and the target's.
        return switch op.binary {
        case nil:
            .assign(current.place, value)
        case let binaryOp?:
            compoundAssign(value, CheckedBinaryOperator(binaryOp), spelled: op.rawValue, to: current, in: range)
        }
    }

    /// Checks the value an assignment gives its target. It is checked against the target's type where that is known,
    /// and by itself where the target can't be assigned.
    private func checkAssigned(
        _ expr: borrowing Expr,
        by op: borrowing AssignOperator,
        to type: borrowing RayoType?,
    ) -> CheckedExpr? {
        // A plain assignment takes the value, which must have the place's type. Its target owns what it holds, so
        // the value's position reports a place it can't take.
        if op.binary == nil {
            expressions.check(expr, expecting: type, at: .assignment)
        } else {
            // A compound one reads it, as its operator's right operand, so an untyped value takes the place's type
            // as the other operand's.
            expressions.value(of: expr).flatMap { expressions.settled($0, toward: type, at: .operand) }
        }
    }

    /// Checks a compound assignment such as `x += 1` the way it checks the operation it applies, `x + 1`, so it
    /// reports the same mistakes in the operands.
    private func compoundAssign(
        _ value: consuming CheckedExpr,
        _ op: borrowing CheckedBinaryOperator,
        spelled: borrowing String,
        to place: consuming TypedPlace,
        in range: consuming SourceLocation,
    ) -> CheckedStmt? {
        // The operator reads the target as its left operand. Operands the operator doesn't take were reported.
        let (target, type) = place
        let bare = BarePlace(place: target, placeType: type, range: target.range)
        guard let current = expressions.given(bare, to: .operand),
              expressions.binary(copy op, current, copy value, spelled: spelled, in: range) != nil
        else {
            return nil
        }

        // The operation's value goes back into the target, so the value must widen to the target's type, as an
        // assigned one does; a wider value is reported.
        guard let fitted = expressions.fitted(value, to: Expectation(type, at: .operand)) else {
            return nil
        }
        return .compoundAssign(target, copy op, fitted)
    }
}

/// An assignment's target is a changeable place, though an assignment may also give a whole `let` its value.
extension AssignmentChecker: ChangeablePlaceRules {
    func error(naming nonPlace: NonPlaceName, _ name: String) -> ErrorCode {
        switch nonPlace {
        // `_` names no place; it only drops a value.
        case .underscore:
            .assignToUnderscore
        case .function:
            .assignToFunction(name: name)
        case .method(let type):
            .assignToMethod(name: name, type: type)
        case .type:
            .assignToType(name: name)
        }
    }

    /// An assignment stores a value in its target, so it may give a whole `let` or `ref let` its value. The
    /// initialization check reports each such store but a `let`'s first on a path.
    var change: PlaceChange { .store }

    /// Refuses a part of a `let`, the one place of a `let` that a store may not change.
    func refusal(toChangeLet name: String) -> ErrorCode {
        .changeOfPartOfLet(name: name)
    }

    /// Refuses a part of a `ref let` as a part of a `let`.
    func refusal(toChangeReferenceLet name: String, holdsParts: Bool) -> ErrorCode {
        refusal(toChangeLet: name)
    }
}
