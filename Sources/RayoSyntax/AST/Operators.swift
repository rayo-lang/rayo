/// A prefix operator that negates a number or a Boolean.
public enum UnaryOperator: String, Sendable, Hashable, CaseIterable {
    case negate = "-"
    case not = "!"
}

/// An operator written between two expressions, such as `+` or `==`.
public enum BinaryOperator: String, Sendable, Hashable, CaseIterable {
    case add = "+"
    case subtract = "-"
    case multiply = "*"
    case divide = "/"
    case remainder = "%"

    case equal = "=="
    case notEqual = "!="
    case less = "<"
    case lessEqual = "<="
    case greater = ">"
    case greaterEqual = ">="

    case and = "&&"
    case or = "||"
}

/// An assignment operator, either `=` or a compound operator such as `+=`.
public enum AssignOperator: String, Sendable, Hashable, CaseIterable {
    case assign = "="
    case add = "+="
    case subtract = "-="
    case multiply = "*="
    case divide = "/="
    case remainder = "%="

    /// The binary operator a compound assignment applies.
    public var binary: BinaryOperator? {
        switch self {
        case .assign:
            nil
        case .add:
            .add
        case .subtract:
            .subtract
        case .multiply:
            .multiply
        case .divide:
            .divide
        case .remainder:
            .remainder
        }
    }
}
