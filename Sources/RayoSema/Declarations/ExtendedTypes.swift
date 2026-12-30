import RayoCheckedModule
import RayoDiagnostics
import RayoSource
import RayoSyntax

/// An extension, and the type that it adds members to.
struct Extension {
    let declaration: ExtensionDecl
    /// The type, or nil where the extension names none that takes members.
    let type: RayoType?
}

/// Finds the types that a module's extensions add members to, once the types are laid out and before any member is
/// declared.
struct ExtendedTypes {
    /// The extensions that the target keeps, in source order.
    let kept: [Extension]
    /// Those of each `static if` that failed, whose members are never declared.
    let unresolved: [Extension]

    /// Finds the types of the extensions among `topLevel` with `resolver`. Reports, to `errors`, each kept one whose
    /// type is none that takes members, and each protocol that one lists.
    init(
        in topLevel: borrowing TopLevelDeclarations,
        among resolver: borrowing TypeResolver<NamedTypes>,
        reporting errors: borrowing ErrorList,
    ) {
        // Find the types of those that the target keeps.
        kept = Self.extensions(among: topLevel.kept, resolvedBy: resolver, reporting: errors)
        for conformance in kept.flatMap(\.declaration.conformances) {
            errors.report(.conformanceInExtension, at: conformance.location)
        }

        // Nothing says that the target would keep one of a `static if` that failed, so its errors go nowhere.
        unresolved = Self.extensions(among: topLevel.unresolved, resolvedBy: resolver, reporting: ErrorList())
    }

    /// The extensions among `declarations`, in order, each with the type that `resolver` finds for it.
    private static func extensions(
        among declarations: borrowing [Declaration],
        resolvedBy resolver: borrowing TypeResolver<NamedTypes>,
        reporting errors: borrowing ErrorList,
    ) -> [Extension] {
        var extensions: [Extension] = []
        for declaration in copy declarations {
            // No other declaration adds to a type.
            guard case .extension(let parsed) = declaration.kind else {
                continue
            }

            // Keep the extension with the type that its header names.
            let type = type(extendedBy: parsed, among: resolver, reporting: errors)
            extensions.append(Extension(declaration: parsed, type: type))
        }
        return extensions
    }

    /// The type that `declaration` adds members to, or nil where the type failed, or after reporting one that names no
    /// type or that takes no members yet.
    private static func type(
        extendedBy declaration: borrowing ExtensionDecl,
        among resolver: borrowing TypeResolver<NamedTypes>,
        reporting errors: borrowing ErrorList,
    ) -> RayoType? {
        // Find the type that the header names. One that names none was reported.
        guard let type = resolver.resolve(declaration.type, insideBodyOf: nil, reporting: errors) else {
            return nil
        }

        // A type that the language gives no name of its own takes no members, and Void has no value to call one on.
        switch type {
        case .scalar,
            .named:
            return type
        case .array,
            .pointer,
            .void:
            errors.report(.unsupportedExtendedType(type: resolver.typeName(of: type)), at: declaration.type.location)
            return nil
        }
    }
}
