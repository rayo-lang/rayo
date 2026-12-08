/// What a function is declared in: its module, or the body of a struct.
public enum FunctionOwner: Equatable, Sendable {
    /// One of the module's own functions.
    case module
    /// A static function of the struct, which a call reaches through the struct.
    case staticFunction(of: StructID)
    /// A method of the struct, which takes a value of it as its first parameter, `self`.
    case method(of: StructID)
}
