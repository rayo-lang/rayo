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
        // Check the target. An assignment may give a whole `let` its value, and the initialization check reports each
        // such store but the `let`'s first on a path.
        let current = expressions.place(target, as: .target)
        let mayChange = current.map { expressions.allows(.store, to: $0.place) } ?? false

        // Check the value against the target's type, which is known even where the target can't change.
        let value = checkAssigned(valueExpr, by: op, to: current?.type)
        guard let current, mayChange, let value else {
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

    /// Checks the value an assignment gives its target, whose type is nil where the target failed.
    private func checkAssigned(
        _ expr: borrowing Expr,
        by op: borrowing AssignOperator,
        to type: borrowing RayoType?,
    ) -> CheckedExpr? {
        // A value that failed was reported.
        guard let value = expressions.value(of: expr) else {
            return nil
        }

        // A plain assignment's target owns what it holds, so the value's position reports a place it can't take. A
        // compound one only reads the value, as its operator's right operand.
        let position: Position = op == .assign ? .assignment : .operand

        // Beside a target that failed, the value reports only its own mistakes.
        guard let type = copy type else {
            reportMistakes(in: value, at: position)
            return nil
        }

        // A plain assignment's value must have the place's type. A compound one's takes that type where it is
        // untyped, as the other operand's, and the operator says whether the two fit.
        return if op == .assign {
            expressions.settled(value, expecting: Expectation(type, at: position))
        } else {
            expressions.settled(value, toward: type, at: position)
        }
    }

    /// Reports the mistakes that `value` has whatever type its target would have given it, where the target failed.
    private func reportMistakes(in value: borrowing CheckedValue, at position: borrowing Position) {
        // A value that waits for the target's type isn't settled to one of its own, which might not be the target's.
        if case .waiting(let waiting) = copy value, waitsForType(waiting) {
            waiting.reportErrors(by: expressions)
            return
        }

        // Any other has a type already, so its position says whether it takes the value, as it refuses a bare place.
        _ = expressions.settled(copy value, toward: nil, at: copy position)
    }

    /// Whether `value` waits for its target to give it a type, as a case written by shorthand or an array literal does.
    private func waitsForType(_ value: borrowing WaitingValue) -> Bool {
        switch copy value {
        case .numberLiteral,
            .operation,
            .arrayLiteral,
            .implicitMember:
            true
        case .missingResult,
            .barePlace,
            .lentPlace,
            .mutablyLentPlace:
            false

        // Neither waits where the value that it ends in has a type.
        case .block, .branched:
            value.type == nil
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
