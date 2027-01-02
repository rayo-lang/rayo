public import RayoSource

/// A function, initializer, `deinit`, type or extension declared at the top level of a file or inside a type.
public struct Declaration: SyntaxNode {
    public let kind: DeclarationKind
    public let location: SourceLocation

    /// The functions, initializers and nested types in the body of a type or an extension, in source order.
    public var members: [Declaration] {
        switch kind {
        case .structure(let type):
            type.members
        case .enumeration(let type):
            type.members
        case .extension(let parsed):
            parsed.members
        case .function,
            .initializer,
            .deinitializer,
            .failed,
            .failedExtension:
            []
        }
    }

    /// The name the parser found, if any.
    public var name: String? { identifier?.text }

    /// The names the parser found. Only misplaced fields or cases have several.
    public var names: [String] {
        if case .failed(let failed) = kind {
            failed.identifiers.map(\.text)
        } else {
            [name].compactMap(\.self)
        }
    }

    public var identifier: Identifier? {
        switch kind {
        case .function(let function):
            function.identifier
        case .initializer,
            .deinitializer,
            .extension,
            .failedExtension:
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
            .initializer,
            .deinitializer,
            .extension,
            .failedExtension:
            false
        case .structure,
            .enumeration:
            true
        case .failed(let failed):
            failed.kind == .type
        }
    }
}

/// The parsed contents of a function, initializer, `deinit`, type or extension declaration.
public enum DeclarationKind: Sendable {
    case function(FuncDecl)
    case initializer(InitDecl)
    case deinitializer(DeinitDecl)
    case structure(StructDecl)
    case enumeration(EnumDecl)
    case `extension`(ExtensionDecl)

    /// A declaration that failed to parse, which keeps its name and what it would have declared.
    case failed(FailedDecl)
    /// An extension that failed to parse, which keeps the type and the members that the parser could read.
    case failedExtension(FailedExtension)
}

/// A declaration whose name the parser could read.
public protocol NamedDeclaration: Sendable {
    var identifier: Identifier { get }
}

extension NamedDeclaration {
    public var name: String { identifier.text }
}
