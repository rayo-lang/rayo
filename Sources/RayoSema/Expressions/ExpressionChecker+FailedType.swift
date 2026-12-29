import RayoCheckedModule
import RayoSyntax

extension ExpressionChecker {
    /// Reports the mistakes that `value` has at `position` whatever type the position would have given it, where that
    /// type failed.
    func reportMistakes(in value: borrowing CheckedValue, at position: borrowing Position) {
        // A value that waits for the position's type isn't settled to one of its own, which might not be that type.
        if case .waiting(let waiting) = copy value, waitsForType(waiting) {
            waiting.reportErrors(by: self)
            return
        }

        // Any other has a type already, so its position says whether it takes the value, as it refuses a bare place.
        _ = settled(copy value, toward: nil, at: copy position)
    }

    /// Whether `value` waits for its position to give it a type, as a case written by shorthand or an array literal
    /// does.
    private func waitsForType(_ value: borrowing WaitingValue) -> Bool {
        switch copy value {
        case .numberLiteral,
            .operation,
            .arrayLiteral,
            .implicitMember:
            true
        case .missingResult,
            .typeValue,
            .barePlace,
            .lentPlace,
            .mutablyLentPlace:
            false

        // Neither waits where the value that it ends in has a type.
        case .block, .branched:
            value.type == nil
        }
    }
}
