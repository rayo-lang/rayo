import RayoCheckedModule
import RayoDiagnostics
import RayoSource
import RayoSyntax

/// The members that an extension adds, and the type that it adds them to.
struct Extension {
    let type: ExtendedType
    /// Declarations in the extension's body, in source order.
    let members: [Declaration]
}

/// What the header of an extension names as the type that the extension adds members to.
enum ExtendedType {
    /// A type that takes members.
    case open(RayoType)
    /// A type that takes no members yet, such as an array.
    case closed(RayoType)
    /// A type whose own declaration failed, so that the uses of its values report nothing.
    case failed
    /// No type that the header tells, so the extension may have meant any.
    case unknown

    /// The type that the extension's members are declared in, or nil where there is none.
    var openType: RayoType? {
        guard case .open(let type) = self else {
            return nil
        }
        return type
    }
}

/// Finds the types that a module's extensions add members to, once the types are laid out and before any member is
/// declared.
struct ExtendedTypes {
    /// The extensions that the target keeps, in source order.
    let kept: [Extension]
    /// Those that failed to parse, or whose `static if` failed, whose members are never declared.
    let failed: [Extension]

    /// Finds the types of the extensions among `topLevel` with `resolver`. Reports, to `errors`, each kept one whose
    /// type is none that takes members, and each protocol that one lists.
    init(
        in topLevel: borrowing TopLevelDeclarations,
        among resolver: borrowing TypeResolver<NamedTypes>,
        reporting errors: borrowing ErrorList,
    ) {
        // Find the types of those that the target keeps.
        let parsed = topLevel.kept.compactMap(\.parsedExtension)
        kept = parsed.map { [resolver = copy resolver, errors = copy errors] declaration in
            Extension(
                type: Self.type(writtenAs: declaration.type, among: resolver, reporting: errors),
                members: declaration.members,
            )
        }
        for conformance in parsed.flatMap(\.conformances) {
            errors.report(.conformanceInExtension, at: conformance.location)
        }

        // One that failed to parse was reported there, and nothing says that the target would keep one of a
        // `static if` that failed, so the errors of their types go nowhere.
        let ignored = ErrorList()
        failed = (topLevel.kept.compactMap(\.failedExtension) + topLevel.unresolved.compactMap(\.extensionParts))
            .map { [resolver = copy resolver] type, members in
                Extension(
                    type: type.map { Self.type(writtenAs: $0, among: resolver, reporting: ignored) } ?? .unknown,
                    members: members,
                )
            }
    }

    /// The type that an extension's header writes as `written`. Reports one that names no type, and one that takes no
    /// members yet.
    private static func type(
        writtenAs written: borrowing TypeExpr,
        among resolver: borrowing TypeResolver<NamedTypes>,
        reporting errors: borrowing ErrorList,
    ) -> ExtendedType {
        // Find the type that the header names. One whose declaration failed is reported there, and not here.
        let reportedBefore = errors.list.count
        guard let type = resolver.resolve(written, insideBodyOf: nil, reporting: errors) else {
            return errors.list.count == reportedBefore ? .failed : .unknown
        }

        // A type that the language gives no name of its own takes no members, and Void has no value to call one on.
        switch type {
        case .scalar,
            .named:
            return .open(type)
        case .array,
            .pointer,
            .void:
            errors.report(.unsupportedExtendedType(type: resolver.typeName(of: type)), at: written.location)
            return .closed(type)
        }
    }
}

private extension Declaration {
    /// The extension that the declaration is, or nil for one that failed or for any other declaration.
    var parsedExtension: ExtensionDecl? {
        guard case .extension(let parsed) = kind else {
            return nil
        }
        return parsed
    }

    /// What an extension that failed to parse names and holds, or nil for one that parsed or for any other declaration.
    var failedExtension: (type: TypeExpr?, members: [Declaration])? {
        guard case .failedExtension(let failed) = kind else {
            return nil
        }
        return (failed.type, failed.members)
    }

    /// What the extension names and holds, whether or not it parsed, or nil for any other declaration.
    var extensionParts: (type: TypeExpr?, members: [Declaration])? {
        parsedExtension.map { ($0.type, $0.members) } ?? failedExtension
    }
}
