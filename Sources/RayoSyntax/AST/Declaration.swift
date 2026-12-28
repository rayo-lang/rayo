public import RayoSource

/// A function, `deinit` or type declared at the top level of a file or inside another type.
public struct Declaration: SyntaxNode {
    public let kind: DeclarationKind
    public let location: SourceLocation

    /// The functions and nested types in a type's body, in source order.
    public var members: [Declaration] {
        switch kind {
        case .structure(let type):
            type.members
        case .enumeration(let type):
            type.members
        case .function,
            .deinitializer,
            .failed:
            []
        }
    }

    /// The name the parser found, if any.
    public var name: String? { identifier?.text }

    public var identifier: Identifier? {
        switch kind {
        case .function(let function):
            function.identifier
        case .deinitializer:
            nil
        case .structure(let structure):
            structure.identifier
        case .enumeration(let type):
            type.identifier
        case .failed(let failed):
            failed.identifier
        }
    }

    /// Whether this is a struct or enum declaration.
    public var declaresType: Bool {
        switch kind {
        case .function,
            .deinitializer:
            false
        case .structure,
            .enumeration:
            true
        case .failed(let failed):
            failed.kind == .type
        }
    }
}

/// The parsed contents of a function, `deinit` or type declaration.
public enum DeclarationKind: Sendable {
    case function(FuncDecl)
    case deinitializer(DeinitDecl)
    case structure(StructDecl)
    case enumeration(EnumDecl)

    /// A declaration that failed to parse, which keeps its name and what it would have declared.
    case failed(FailedDecl)
}

/// A declaration whose name the parser could read.
public protocol NamedDeclaration: Sendable {
    var identifier: Identifier { get }
}

extension NamedDeclaration {
    public var name: String { identifier.text }
}
