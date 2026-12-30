/// Where a function is declared and whether it needs an instance.
public enum FunctionOwner: Equatable, Sendable {
    /// The module declares the function outside any type.
    case module
    /// A call uses the type's name to select the function.
    case staticFunction(of: RayoType)
    /// A method takes the instance as its first argument, `self`.
    case method(of: RayoType)
    /// An initializer in the type's body, which makes a value of the type from its arguments.
    case initializer(of: RayoType)
    /// The type's `deinit`, which takes the value being destroyed as its only argument, `self`.
    case deinitializer(of: StructID)

    /// The type that the function is a member of, or nil for a module's function.
    public var type: RayoType? {
        switch self {
        case .module:
            nil
        case .staticFunction(let type),
            .method(let type),
            .initializer(let type):
            type
        case .deinitializer(let id):
            .named(.structure(id))
        }
    }

    /// `name`, a function's own, after the name of the type that declares it where one does, such as `Enemy.boss`.
    public func qualifying(_ name: borrowing String) -> String {
        if let type {
            "\(type).\(name)"
        } else {
            copy name
        }
    }
}
