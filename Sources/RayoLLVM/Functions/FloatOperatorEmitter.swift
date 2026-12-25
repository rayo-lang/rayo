import LLVM
import RayoCheckedModule

/// Emits the IR's operators on floats, each as one IEEE 754 operation rounded to its operands' type. No instruction
/// carries a flag that lets LLVM fuse, reorder or approximate it, so each gives the same bits in every build. None
/// panics.
struct FloatOperatorEmitter {
    /// Emits `op` on `operand`, a float, at the builder's position and returns its value.
    func emit(
        _ op: borrowing CheckedUnaryOperator,
        on operand: borrowing AnyValue,
        with builder: borrowing Builder,
    ) -> AnyValue {
        switch op {
        // Negation flips the sign, that of a zero too, which subtracting from 0 would leave.
        case .negate:
            builder.negate(float(operand)).anyValue
        case .not:
            preconditionFailure("checking lets no '!' take a float")
        }
    }

    /// Emits `left op right`, two floats of one type, at the builder's position and returns its value.
    func emit(
        _ op: borrowing CheckedBinaryOperator,
        _ left: borrowing AnyValue,
        _ right: borrowing AnyValue,
        with builder: borrowing Builder,
    ) -> AnyValue {
        // Read the operands as floats.
        let (left, right) = (float(left), float(right))

        // Emit the operator on them.
        return switch op {
        case .arithmetic(let arithmetic):
            emitArithmetic(arithmetic, left, right, with: builder).anyValue
        case .comparison(let comparison):
            builder.compare(predicate(of: comparison), left, right).anyValue
        }
    }

    private func emitArithmetic(
        _ op: borrowing ArithmeticOperator,
        _ left: borrowing FloatValue,
        _ right: borrowing FloatValue,
        with builder: borrowing Builder,
    ) -> FloatValue {
        switch op {
        case .add:
            builder.add(left, right)
        case .subtract:
            builder.subtract(left, right)
        case .multiply:
            builder.multiply(left, right)
        case .divide:
            builder.divide(left, right)
        case .remainder:
            preconditionFailure("checking lets no '%' take a float")
        }
    }

    /// What a comparison by `op` tests.
    private func predicate(of op: borrowing ComparisonOperator) -> FloatPredicate {
        switch op {
        case .equal:
            .equal
        case .notEqual:
            .notEqual
        case .less:
            .less
        case .lessEqual:
            .lessEqual
        case .greater:
            .greater
        case .greaterEqual:
            .greaterEqual
        }
    }

    /// `value`, which must be a float.
    private func float(_ value: borrowing AnyValue) -> FloatValue {
        guard let float = FloatValue(value) else {
            preconditionFailure("a value of a floating-point type is held as an LLVM float")
        }
        return float
    }
}
