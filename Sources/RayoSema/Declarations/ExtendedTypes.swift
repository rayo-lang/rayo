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
    /// A type that the extension adds nothing to, since it takes no members yet, as an array, or another declaration
    /// has its name too.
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
    /// Those that failed to parse, whose `static if` failed, or that another declaration's body holds, whose members
    /// are never declared.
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

        // One that failed to parse was reported there, and so is one in another declaration's body. Nothing says that
        // the target would keep one of a `static if` that failed. So the errors of their types go nowhere.
        let ignored = ErrorList()
        failed = Self.partsOfFailed(in: topLevel).map { [resolver = copy resolver] type, members in
            Extension(
                type: type.map { Self.type(writtenAs: $0, among: resolver, reporting: ignored) } ?? .unknown,
                members: members,
            )
        }
    }

    /// The names of a module's types, which `resolver` finds, with those that the bodies of the extensions among
    /// `topLevel` declare as names that the bodies can't hold.
    static func refusingTypes(
        inExtensionsOf topLevel: borrowing TopLevelDeclarations,
        among resolver: borrowing TypeResolver<TypeNames>,
    ) -> TypeNames {
        // What is wrong with an extension's type is reported where its members are declared.
        let ignored = ErrorList()
        var names = resolver.types
        let parsed = topLevel.kept.compactMap(\.parsedExtension).map { ($0.type, $0.members) }
        for case (let written?, let members) in parsed + partsOfFailed(in: topLevel) {
            switch type(writtenAs: written, among: resolver, reporting: ignored) {
            case .open(let type),
                .closed(let type):
                names.declareRefused(among: members, inBodyOf: type)
            // No body of a known type holds them.
            case .failed,
                .unknown:
                continue
            }
        }
        return names
    }

    /// What each extension among `topLevel` whose members are never declared names and holds: those outside every body
    /// first, and then those in one.
    private static func partsOfFailed(
        in topLevel: borrowing TopLevelDeclarations,
    ) -> [(type: TypeExpr?, members: [Declaration])] {
        topLevel.kept.compactMap(\.failedExtension)
            + topLevel.unresolved.compactMap(\.extensionParts)
            + (topLevel.kept + topLevel.unresolved).flatMap(\.extensionsInBody)
    }

    /// The type that an extension's header writes as `written`. Reports one that names no type, and one that takes no
    /// members yet.
    private static func type<Types: TypeLookup>(
        writtenAs written: borrowing TypeExpr,
        among resolver: borrowing TypeResolver<Types>,
        reporting errors: borrowing ErrorList,
    ) -> ExtendedType {
        // A name that two declarations have was reported at the second. The first is still a type whose bodies are
        // checked, and they may use the members.
        if let type = resolver.contestedType(writtenAs: written) {
            return .closed(type)
        }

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

    /// What each extension in the declaration's body names and holds, at any depth.
    var extensionsInBody: [(type: TypeExpr?, members: [Declaration])] {
        (failedExtension?.members ?? members).flatMap { member in
            [member.extensionParts].compactMap(\.self) + member.extensionsInBody
        }
    }
}
