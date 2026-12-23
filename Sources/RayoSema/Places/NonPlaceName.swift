import RayoDiagnostics

/// What a bare name stands for where a position expects a place and the name names none.
enum NonPlaceName {
    /// `_`, which only drops a value or leaves a parameter unnamed.
    case underscore
    /// The functions of the name that a body reaches, but for a method.
    case function
    /// A method of the type.
    case method(of: TypeName)
    /// A type's name.
    case type
}
