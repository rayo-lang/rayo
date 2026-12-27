extension CheckedArgument {
    /// Whether passing the argument may change a place: a place lent for change does, and a value may.
    public var mayChangePlaces: Bool {
        switch self {
        case .mutable:
            true
        case .borrowed(let value),
            .owned(let value):
            value.mayChangePlaces
        }
    }
}
