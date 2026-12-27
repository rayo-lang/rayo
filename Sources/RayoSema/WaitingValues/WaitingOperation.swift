import RayoCheckedModule
import RayoDiagnostics
import RayoSource
import RayoSyntax

/// An operator on numbers whose operands each wait for a type, checked on its own. It has no type either until its
/// position gives one, which the operands then settle to.
struct WaitingOperation {
    /// What the operator does, with its operands.
    enum Operator {
        /// `-operand`.
        case negate(CheckedValue)
        /// `left op right`.
        case arithmetic(ArithmeticOperator, CheckedValue, CheckedValue)

        /// The operands, in source order.
        var operands: [CheckedValue] {
            switch self {
            case .negate(let operand):
                [operand]
            case .arithmetic(_, let left, let right):
                [left, right]
            }
        }
    }

    fileprivate let op: Operator
    /// Where the source writes the operator with its operands.
    fileprivate let range: SourceLocation
    /// The type that the operands settle to together where the position gives none, or nil where they have none.
    let defaultType: RayoType?

    /// The operator `op`, which the source gives at `range`, where `declarations` gives the members that an implicit
    /// member names.
    init(_ op: consuming Operator, range: consuming SourceLocation, in declarations: borrowing Declarations) {
        // An operand works out its own default when it is made, so making each operator of a chain costs the same.
        defaultType = CheckedValue.sharedDefault(of: op.operands, in: declarations)
        self.op = op
        self.range = range
    }
}

extension WaitingOperation: TypeWaitingForm {
    /// None: no operand fixes a type.
    var type: RayoType? { nil }

    /// Whether `type` is a kind of number that the operands settle to: a floating-point type, or an integer type where
    /// their default is one.
    func canSettle(to type: borrowing RayoType) -> Bool {
        guard let defaultType, defaultType.isNumber else {
            return false
        }
        return type.isFloatingPoint || type.isInteger && defaultType.isInteger
    }

    /// Whether `type` is a number type that has every operator in the value. The value of a literal in it doesn't
    /// count, since no arithmetic is worked out here.
    func fits(_ type: borrowing RayoType, in declarations: borrowing Declarations) -> Bool {
        // The operands must be able to settle to the type.
        guard canSettle(to: type) else {
            return false
        }

        // The type must have the operator, and each one in the operands.
        let hasOperator = switch op {
        case .negate:
            type.isSigned
        case .arithmetic(let arithmetic, _, _):
            arithmetic.operands.includes(type)
        }
        return hasOperator && op.operands.allSatisfy { $0.fitsApartFromLiterals(type, in: declarations) }
    }

    /// Whether an operand names a member that failed.
    func namesFailedMember(in type: borrowing RayoType, among declarations: borrowing Declarations) -> Bool {
        op.operands.contains { $0.namesFailedMember(in: type, among: declarations) }
    }

    func settled(toward type: borrowing RayoType?, by expressions: borrowing ExpressionChecker) -> CheckedExpr? {
        WaitingOperationChecker(operation: self, expressions: copy expressions).settled(toward: type)
    }

    /// Reports the operands' errors, and the operator's own where each operand has a type to settle to. Where one has
    /// none, the failed expression might have given it, so its lack isn't reported.
    func reportErrors(by expressions: borrowing ExpressionChecker) {
        if op.operands.contains(where: { $0.typeOrDefault == nil }) {
            expressions.reportSettlingErrors(of: op.operands)
        } else {
            _ = settled(toward: nil, by: expressions)
        }
    }
}

/// Settles an operator whose operands wait for a type: each operand to one type, then the operator on their values.
private struct WaitingOperationChecker {
    let operation: WaitingOperation
    let expressions: ExpressionChecker

    private var errors: BodyErrors { expressions.errors }

    /// Settles the operator to `type` where its operands can settle to it, and otherwise to its default type.
    func settled(toward type: borrowing RayoType?) -> CheckedExpr? {
        // A position that gives no type settles the operands to their default.
        guard let expected = copy type else {
            return settled(to: operation.defaultType)
        }

        // One that expects a number type settles them to it.
        if operation.canSettle(to: expected) {
            return settled(to: expected)
        }

        // A float literal is no integer, so the first operand that holds one reports it, as the only error.
        if expected.isInteger, operation.defaultType?.isFloatingPoint == true,
           let float = operation.op.operands.first(where: { $0.typeOrDefault?.isFloatingPoint == true }) {
            return expressions.settled(float, expecting: Expectation(expected, at: .operand))
        }

        // A position whose type takes no number settles the operands to their default, and reports the value as a
        // mismatch. An error in them stands in its place, and the value then fails, which taints the body.
        let reportedBefore = errors.count
        let settled = settled(to: operation.defaultType)
        guard errors.count == reportedBefore else {
            errors.taint()
            return nil
        }
        return settled
    }

    /// Settles each operand to `type`, or on its own where that is nil, and applies the operator to their values.
    private func settled(to type: borrowing RayoType?) -> CheckedExpr? {
        switch operation.op {
        case .negate(let operand):
            negation(of: operand, as: type)
        case .arithmetic(let arithmetic, let left, let right):
            self.arithmetic(arithmetic, left, right, as: type)
        }
    }

    /// Settles `-operand` to `type`, reporting it where `type` has no sign.
    private func negation(of operand: borrowing CheckedValue, as type: borrowing RayoType?) -> CheckedExpr? {
        // An operand of a type with no sign isn't settled, since a negation in it would report the same mistake again.
        if let type = copy type, !expressions.isNegatable(type, in: operation.range) {
            return nil
        }

        // An operand that failed was reported.
        guard let settled = settled(operand, to: type) else {
            return nil
        }
        return expressions.negation(of: settled, in: operation.range)
    }

    /// Settles `left op right` to `type`, reporting operands that the operator doesn't take.
    private func arithmetic(
        _ op: borrowing ArithmeticOperator,
        _ left: borrowing CheckedValue,
        _ right: borrowing CheckedValue,
        as type: borrowing RayoType?,
    ) -> CheckedExpr? {
        // Both operands settle, so each one's errors are reported. An operand that failed was reported.
        let left = settled(left, to: type)
        let right = settled(right, to: type)
        guard let left, let right else {
            return nil
        }
        return expressions.binary(.arithmetic(copy op), left, right, spelled: op.spelling, in: operation.range)
    }

    /// Settles `operand` to `type`, or on its own where that is nil.
    private func settled(_ operand: borrowing CheckedValue, to type: borrowing RayoType?) -> CheckedExpr? {
        if let type = copy type {
            expressions.settled(copy operand, expecting: Expectation(type, at: .operand))
        } else {
            expressions.settled(copy operand, toward: nil, at: .operand)
        }
    }
}
