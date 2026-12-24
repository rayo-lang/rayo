/// What a binary operator does to its operands, once checked. Arithmetic and comparisons compute their value from
/// both operands. `&&` and `||` evaluate the right operand only when the left one doesn't decide the value.
public enum CheckedBinaryOperator: Hashable, Sendable {
    case add
    case subtract
    case multiply
    case divide
    case remainder

    case equal
    case notEqual
    case less
    case lessEqual
    case greater
    case greaterEqual

    case and
    case or
}
