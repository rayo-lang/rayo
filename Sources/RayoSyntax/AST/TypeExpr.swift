public import RayoSource

/// A type as written in the source, before the compiler resolves its name or checks its use.
public indirect enum TypeExpr: SyntaxNode {
    /// A type name such as `Int` or `Player`.
    case named(String, location: SourceLocation)
    /// The empty tuple type `()`.
    case void(location: SourceLocation)
    /// A fixed-size array such as `[4 of Int]`.
    case array(count: UInt64, element: TypeExpr, location: SourceLocation)
    /// A pointer type such as `*Int`.
    case pointer(TypeExpr, location: SourceLocation)

    public var location: SourceLocation {
        switch self {
        case .named(_, let location),
            .void(let location),
            .array(_, _, let location),
            .pointer(_, let location):
            location
        }
    }

    /// The type formatted in Rayo syntax.
    public var spelling: String {
        switch self {
        case .named(let name, _):
            name
        case .void:
            "()"
        case .array(let count, let element, _):
            "[\(count) of \(element.spelling)]"
        case .pointer(let pointee, _):
            "*\(pointee.spelling)"
        }
    }
}
