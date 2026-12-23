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
        // Check both sides, so each one's errors are reported. An assignment may also give a whole `let` its value,
        // and the initialization check reports each such store but the `let`'s first on a path.
        let current = expressions.changedPlace(target, by: .store)
        let value = checkAssigned(valueExpr, by: op, to: current?.type)
        guard let current, let value else {
            return nil
        }

        // Store the value, or what the operator makes of it and the target's.
        return switch op.arithmetic {
        case nil:
            .assign(current.place, value)
        case let arithmetic?:
            compoundAssign(value, arithmetic, spelled: op.rawValue, to: current, in: range)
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
        if op == .assign {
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
        _ op: borrowing ArithmeticOperator,
        spelled: borrowing String,
        to place: consuming TypedPlace,
        in range: consuming SourceLocation,
    ) -> CheckedStmt? {
        // The operator reads the target as its left operand. Operands the operator doesn't take were reported.
        let (target, type) = place
        let bare = BarePlace(place: target, placeType: type, range: target.range)
        guard let current = expressions.given(bare, to: .operand),
              expressions.binary(.arithmetic(copy op), current, copy value, spelled: spelled, in: range) != nil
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
