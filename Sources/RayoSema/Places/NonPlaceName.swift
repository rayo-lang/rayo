import RayoDiagnostics

/// What a bare name stands for where a position expects a place and the name names none.
enum NonPlaceName {
    /// `_`, which only drops a value or leaves a parameter unnamed.
    case underscore
    /// The functions of the name that a body reaches, but for a method, or an enum's case, with a payload or without.
    case function
    /// A method of the type.
    case method(of: TypeName)
    /// A type's name.
    case type

    /// The error for `name`, which stands for this where a position names a place as `role`.
    func error(naming name: consuming String, as role: borrowing PlaceRole) -> ErrorCode {
        switch role {
        case .value:
            errorAsValue(naming: name)
        case .target:
            errorAsTarget(naming: name)
        }
    }

    /// The error for `name` where an expression gives a value or lends a place.
    private func errorAsValue(naming name: consuming String) -> ErrorCode {
        switch self {
        case .underscore:
            .underscoreValue
        case .function:
            .functionAsValue(name: name)
        case .method(let type):
            .methodAsValue(name: name, type: type)
        case .type:
            .typeAsValue(name: name)
        }
    }

    /// The error for `name` where an assignment expects its target.
    private func errorAsTarget(naming name: consuming String) -> ErrorCode {
        switch self {
        case .underscore:
            .assignToUnderscore
        case .function:
            .assignToFunction(name: name)
        case .method(let type):
            .assignToMethod(name: name, type: type)
        case .type:
            .assignToType(name: name)
        }
    }
}
