/// Where a function is declared and whether it needs an instance.
public enum FunctionOwner: Equatable, Sendable {
    /// The module declares the function outside any type.
    case module
    /// A call uses the struct or enum name to select the function.
    case staticFunction(of: StructID)
    /// A method takes the instance as its first argument, `self`.
    case method(of: StructID)
}
