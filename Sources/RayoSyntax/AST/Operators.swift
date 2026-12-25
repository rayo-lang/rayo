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

/// An operator that makes a range from its lower bound to its upper one.
public enum RangeOperator: String, Sendable, Hashable, CaseIterable {
    /// The range leaves its upper bound out.
    case halfOpen = "..<"
    /// The range holds its upper bound.
    case closed = "..."
}

/// An assignment operator, either `=` or a compound operator such as `+=`.
public enum AssignOperator: String, Sendable, Hashable, CaseIterable {
    case assign = "="
    case add = "+="
    case subtract = "-="
    case multiply = "*="
    case divide = "/="
    case remainder = "%="
}
