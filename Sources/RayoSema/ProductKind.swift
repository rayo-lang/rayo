/// The product determines which functions can be called from outside the module.
public enum ProductKind: Sendable {
    /// Every function, including one named `main`, is an ordinary declaration.
    case library
    /// Require a top-level `main` in the input module.
    case executable
}
