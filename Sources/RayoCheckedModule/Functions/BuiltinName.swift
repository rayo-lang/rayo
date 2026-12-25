/// Where a built-in's name lives in the prelude.
public enum BuiltinName: Hashable {
    /// A free function of the prelude, such as `ptr(to:)`.
    case function(String)
    /// An initializer of a prelude type, such as `Int(_: Float)`.
    case initializer(of: RayoType)
    /// A method that a call reaches through a value, such as a pointer's `advanced(by:)`, which takes the value before
    /// the call's arguments.
    case method(String)

    /// The name a call writes to reach the built-in: an initializer's is its type's.
    public var spelling: String {
        switch self {
        case .function(let name),
            .method(let name):
            name
        case .initializer(let type):
            type.description
        }
    }
}
