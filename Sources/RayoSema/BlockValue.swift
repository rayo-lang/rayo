import RayoCheckedProgram
import RayoSource

/// An `unsafe` block used for its value, checked on its own: its statements, and the value of the expression it ends
/// in, which stands in the block's position, since the block gives it there, and so settles as the block does.
struct BlockValue {
    let statements: [CheckedStmt]
    let value: CheckedValue
    /// Where the source writes the whole block.
    let range: SourceRange

    /// The block that runs `statements`, then gives `settled`, the value it ends in once its position settles it.
    private func block(giving settled: CheckedExpr) -> CheckedExpr {
        CheckedExpr(kind: .block(statements: statements, value: settled), type: settled.type, range: range)
    }
}

extension BlockValue: WaitingValue {
    var type: RayoType? { value.type }

    var defaultType: RayoType? { value.typeOrDefault }

    var arrayLevels: Int { value.arrayLevels }

    func fits(_ type: RayoType, in declarations: Declarations) -> Bool {
        value.fits(type, in: declarations)
    }

    func canSettle(to type: RayoType, in declarations: Declarations) -> Bool {
        value.canSettle(to: type, in: declarations)
    }

    var lendsPlace: Bool { value.lendsPlace }

    var mayLendPlace: Bool { value.mayLendPlace }

    var lendsForChange: Bool { value.lendsForChange }

    /// Settles the value the block ends in toward `type`, standing in `position`, the block's.
    func settled(toward type: RayoType?, at position: Position, by expressions: ExpressionChecker) -> CheckedExpr? {
        // A parameter that borrows its argument for change takes a place, which a block is not: its value settles as
        // one that is only read, and the block gives a temporary, which the parameter refuses.
        if position.borrowsForChange {
            return expressions.settled(value, toward: type, at: .operand).flatMap {
                expressions.taken(block(giving: $0), by: position)
            }
        }
        return expressions.settled(value, toward: type, at: position).map(block(giving:))
    }

    /// Settles the value the block ends in to the type `expected` names, standing in the block's position.
    func settled(expecting expected: Expectation, by expressions: ExpressionChecker) -> CheckedExpr? {
        if expected.position.borrowsForChange {
            let valueExpected = Expectation(expected.type, at: .operand, mismatch: expected.mismatch)
            return expressions.settled(value, expecting: valueExpected).flatMap {
                expressions.taken(block(giving: $0), by: expected.position)
            }
        }
        return expressions.settled(value, expecting: expected).map(block(giving:))
    }

    func reportErrors(by expressions: ExpressionChecker) {
        expressions.reportSettlingErrors(of: [value])
    }
}

private extension Position {
    /// Whether the position is a parameter that borrows its argument for change.
    var borrowsForChange: Bool {
        if case .argument(let parameter) = self { parameter.convention == .mutable } else { false }
    }
}
