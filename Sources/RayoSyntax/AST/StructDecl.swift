/// A struct declaration with its stored fields, methods and nested types.
public struct StructDecl: NamedDeclaration {
    public let identifier: Identifier
    /// Stored fields in the order they appear in the header.
    public var fields: [FieldDecl]
    /// Declarations in the struct body, in source order.
    public var members: [Declaration]
}
