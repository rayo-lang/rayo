import RayoCheckedModule
import RayoSource

/// An `unsafe` block used for its value, or `unsafe` before an expression, checked on its own: the statements it runs,
/// and the value it ends in, which settles where the block stands.
struct BlockValue {
    let statements: [CheckedStmt]
    let value: CheckedValue
    /// Where the source writes the whole block.
    let range: SourceLocation

    /// The block, over its range, once `settled` is the value it ends in. A block that runs no statements is that
    /// value, whose temporaries end with the statement around it.
    func block(giving settled: CheckedExpr) -> CheckedExpr {
        let kind = statements.isEmpty ? settled.kind : .block(statements: statements, value: settled)
        return CheckedExpr(kind: kind, type: settled.type, range: range)
    }

    /// The block as `position` takes it, where `settle` settles the value it ends in at a position. A block with no
    /// statements to run first gives its position to the value. Any other is a temporary, which a parameter that
    /// borrows its argument for change refuses, once its value settles as one that is only read.
    private func given(
        to position: Position,
        by expressions: ExpressionChecker,
        settling settle: (Position) -> CheckedExpr?,
    ) -> CheckedExpr? {
        guard !statements.isEmpty else {
            return settle(position).map(block(giving:))
        }

        // The block's own temporaries end before its value is used.
        let isTemporary = position.borrowsForChange
        let settled = settle(isTemporary ? .operand : position).map { block(giving: expressions.leavingBlock($0)) }
        return isTemporary ? settled.flatMap { expressions.taken($0, by: position) } : settled
    }
}

extension BlockValue: WaitingForm {
    var type: RayoType? { value.type }

    var defaultType: RayoType? { value.typeOrDefault }

    func fits(_ type: RayoType, in declarations: Declarations) -> Bool {
        value.fits(type, in: declarations)
    }

    func settled(toward type: RayoType?, at position: Position, by expressions: ExpressionChecker) -> CheckedExpr? {
        given(to: position, by: expressions) { expressions.settled(value, toward: type, at: $0) }
    }

    func settled(expecting expected: Expectation, by expressions: ExpressionChecker) -> CheckedExpr? {
        given(to: expected.position, by: expressions) { position in
            expressions.settled(value, expecting: Expectation(expected.type, at: position, mismatch: expected.mismatch))
        }
    }

    func reportErrors(by expressions: ExpressionChecker) {
        expressions.reportSettlingErrors(of: [value])
    }
}
