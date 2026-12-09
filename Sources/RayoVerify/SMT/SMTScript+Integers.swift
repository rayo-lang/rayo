internal import RayoCheckedProgram

/// The integer terms: Rayo's integers are bit vectors of their type's width, and an operation that can fail gives the
/// condition under which it does, beside its value.
extension SMTScript {
    /// The value of `function` applied to `left` and `right`, integers of `type`, and the conditions under which it
    /// panics, each with its reason.
    mutating func arithmetic(
        _ function: ArithmeticFunction, _ left: Term, _ right: Term, of type: ScalarType,
    ) -> (value: Term, failures: [(CheckReason, Term)]) {
        let sort = left.sort
        let value = apply(function.name(signed: type.isSigned), [left, right], giving: sort)
        var failures: [(CheckReason, Term)] = []

        // Division and remainder by zero panic in every build.
        if function == .divide || function == .remainder {
            let reason: CheckReason = function == .divide ? .divisionByZero : .remainderByZero
            failures.append((reason, equal(right, .bits(0, width: sort.width))))
        }

        // The other failures are overflow, which a debug build panics on: computed wide enough that no result
        // overflows, the result differs from the one its type holds. A remainder never overflows.
        if function != .remainder {
            failures.append((.overflow, overflows(function, left, right, of: type, giving: value)))
        }
        return (value, failures)
    }

    /// The condition under which `function` of `left` and `right`, integers of `type`, overflows, where `value` is
    /// the result its type holds.
    private mutating func overflows(
        _ function: ArithmeticFunction, _ left: Term, _ right: Term, of type: ScalarType, giving value: Term,
    ) -> Term {
        let width = left.sort.width
        // A quotient overflows only where the least signed value is divided by -1.
        if function == .divide {
            guard type.isSigned else { return .false }
            let least = Term.bits(-(Int128(1) << (width - 1)), width: width)
            return and(equal(left, least), equal(right, .bits(-1, width: width)))
        }

        // A product needs twice the width, and a sum or difference one bit more.
        let extra = function == .multiply ? width : 1
        let operands = [extend(left, by: extra, signed: type.isSigned), extend(right, by: extra, signed: type.isSigned)]
        let wide = apply(function.name(signed: type.isSigned), operands, giving: .bitVector(width: width + extra))
        return not(equal(wide, extend(value, by: extra, signed: type.isSigned)))
    }

    /// `value`, an integer of `source`, as an integer of `target`, and the condition under which `target` can't hold
    /// it, which panics.
    mutating func convert(_ value: Term, from source: ScalarType, to target: ScalarType) -> (value: Term, fails: Term) {
        let sourceWidth = source.bitWidth
        let targetWidth = target.bitWidth
        let converted = if targetWidth < sourceWidth {
            apply("(_ extract \(targetWidth - 1) 0)", [value], giving: .bitVector(width: targetWidth))
        } else if targetWidth > sourceWidth {
            extend(value, by: targetWidth - sourceWidth, signed: source.isSigned)
        } else {
            value
        }

        // Widened past both, the value and its conversion are one number exactly where the target holds the value.
        let common = max(sourceWidth, targetWidth) + 1
        let original = extend(value, by: common - sourceWidth, signed: source.isSigned)
        let back = extend(converted, by: common - targetWidth, signed: target.isSigned)
        return (converted, not(equal(original, back)))
    }

    /// Whether `left` and `right`, integers of `type`, are ordered as `ordering` says.
    mutating func compare(_ ordering: Ordering, _ left: Term, _ right: Term, of type: ScalarType) -> Term {
        let prefix = type.isSigned ? "bvs" : "bvu"
        return apply(prefix + ordering.rawValue, [left, right], giving: .bool)
    }

    /// `value` with `bits` more bits on top: copies of its sign where it is signed, and zeros where it isn't.
    private mutating func extend(_ value: Term, by bits: Int, signed: Bool) -> Term {
        let function = signed ? "(_ sign_extend \(bits))" : "(_ zero_extend \(bits))"
        return apply(function, [value], giving: .bitVector(width: value.sort.width + bits))
    }
}

/// An integer operation of two operands, which may fail.
enum ArithmeticFunction: Hashable {
    case add, subtract, multiply, divide, remainder

    /// The SMT-LIB function that computes it on integers that are signed or not.
    func name(signed: Bool) -> String {
        switch self {
        case .add: "bvadd"
        case .subtract: "bvsub"
        case .multiply: "bvmul"
        case .divide: signed ? "bvsdiv" : "bvudiv"
        case .remainder: signed ? "bvsrem" : "bvurem"
        }
    }
}

/// An ordering of two integers, by the suffix of the SMT-LIB function that tests it.
enum Ordering: String {
    case less = "lt"
    case lessEqual = "le"
    case greater = "gt"
    case greaterEqual = "ge"
}
