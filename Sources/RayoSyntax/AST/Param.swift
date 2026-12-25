public import RayoSource

/// A function parameter with its name, type and optional default argument.
public struct Param: SyntaxNode, NamedDeclaration {
    /// The argument label defaults to the parameter name. An underscore removes the label.
    public var label: String?
    public let identifier: Identifier
    /// How the parameter borrows its argument, or `nil` if it takes ownership.
    public var convention: ParamConvention?
    /// The type without the borrowing convention.
    public var type: TypeExpr
    /// The expression used when the caller omits this argument.
    public var defaultValue: Expr?
    public var location: SourceLocation

    /// The type including any borrowing prefix, such as `&Enemy`.
    public var spelledType: String {
        (convention?.rawValue ?? "") + type.spelling
    }
}

/// How a parameter borrows its argument.
public enum ParamConvention: String, Sendable {
    /// The function can read the argument.
    case borrowed = "&"
    /// The function can also modify the argument.
    case mutable = "mutable &"
}
