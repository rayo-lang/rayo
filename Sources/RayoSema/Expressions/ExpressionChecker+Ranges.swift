import RayoCheckedModule
import RayoDiagnostics
import RayoSource
import RayoSyntax

/// Checks ranges, whose bounds are operands as those of `+` are.
extension ExpressionChecker {
    /// Checks the range that `op` makes from `lowerExpr` to `upperExpr`, which the source writes at `range`. Returns
    /// nil after reporting bounds that aren't integers of one type.
    func range(
        _ op: borrowing RangeOperator,
        from lowerExpr: borrowing Expr,
        to upperExpr: borrowing Expr,
        in range: consuming SourceLocation,
    ) -> CheckedRange? {
        // Check both bounds, so each one's errors are reported.
        let lower = value(of: lowerExpr)
        let upper = value(of: upperExpr)
        guard let lower, let upper else {
            reportSettlingErrors(of: [lower, upper])
            return nil
        }

        // Bring them to one integer type.
        guard let settled = settledOperands(lower, upper) else {
            return nil
        }
        let bounds = widened(settled.left, settled.right)
        guard numberOperands(of: op.rawValue, bounds.left, bounds.right, taking: .integers, in: copy range),
              case .scalar(let type) = bounds.left.type else {
            return nil
        }
        return CheckedRange(
            lower: bounds.left,
            upper: bounds.right,
            includesUpper: op == .closed,
            type: type,
            range: range,
        )
    }

    /// Reports the range from `lower` to `upper`, which the source writes at `range` where it needs a value.
    func unsupportedRange(
        from lower: borrowing Expr,
        to upper: borrowing Expr,
        in range: consuming SourceLocation,
    ) -> CheckedValue? {
        reportSettlingErrors(of: [value(of: lower), value(of: upper)])
        module.errors.report(.unsupportedRange, at: range)
        return nil
    }
}
