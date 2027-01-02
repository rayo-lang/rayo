import RayoCheckedModule
import RayoDiagnostics
import RayoSource
import RayoSyntax

/// Finds the types that a module's code writes, among the module's own, which `Types` looks up, and the prelude's that
/// none of the module's declarations shadows. A field's type is found before the types are laid out, and a signature's
/// or a body's after.
struct TypeResolver<Types: TypeLookup> {
    /// The module's top-level names, which shadow the prelude's.
    private let names: TopLevelNames
    /// The machine the module is compiled for, which decides the types C's integer aliases name.
    private let target: Target
    /// The types that the prelude's source declares.
    let prelude: NamedTypes
    let types: Types

    /// Finds the types of a module compiled for `target` whose top-level names are `names`, its own among `types`, and
    /// those that the prelude's source declares among `prelude`.
    init(
        names: consuming TopLevelNames,
        for target: consuming Target,
        among types: consuming Types,
        beside prelude: consuming NamedTypes,
    ) {
        self.names = names
        self.target = target
        self.prelude = prelude
        self.types = types
    }

    /// Finds the same names among `types`, the module's own types once more is known of them.
    func finding<Known: TypeLookup>(among types: consuming Known) -> TypeResolver<Known> {
        TypeResolver<Known>(names: names, for: target, among: types, beside: prelude)
    }

    /// The kind of the module's declarations that `name` belongs to, nil when no type or function of the module has it.
    func kind(of name: borrowing String) -> TopLevelNames.Kind? {
        names.kind(of: copy name)
    }

    /// The names that a type of the module has beside another of its types or a function, whose uses may mean either.
    var contestedNames: Set<String> {
        names.contested
    }

    /// The type that took the name `written` before another declaration did too, or nil where `written` is no such
    /// name, or no type took it.
    func contestedType(writtenAs written: borrowing TypeExpr) -> RayoType? {
        guard case .named(let name, _) = copy written, contestedNames.contains(name) else {
            return nil
        }
        return types.type(named: name)
    }

    /// The prelude type called `name`, one of C's integer aliases among them, or nil where no prelude type has the
    /// name or a type or a function of the module shadows it.
    func preludeType(named name: borrowing String) -> RayoType? {
        // A declaration of the module shadows it.
        guard kind(of: name) == nil else {
            return nil
        }

        // The compiler gives the prelude's scalar types and Void, and an alias names one of the target's.
        let name = copy name
        if let type = RayoType.prelude(named: name) {
            return type
        }
        if let alias = CIntegerAlias(rawValue: name) {
            return .scalar(alias.type(on: target))
        }

        // A type of the prelude's source that failed was reported there, and names nothing here.
        return prelude.hasFailed(named: name) ? nil : prelude.type(named: name)
    }

    /// The name an error gives `type`, which tells a prelude type apart from the module's declaration of its name.
    func typeName(of type: borrowing RayoType) -> TypeName {
        // A C alias is the program's own spelling, and resolves only where nothing of the module shadows it.
        if case .scalar(let scalar) = copy type, let alias = scalar.alias {
            return .named(alias.rawValue)
        }

        // Any other type is named by its kind.
        let name = type.description
        return switch type {
        // A type of the module's own is the one its name finds, whatever else has the name.
        case .named where types.type(named: name) == copy type:
            .named(name)
        // A prelude type is shadowed where a type or a function of the module has its name.
        case .scalar,
            .void,
            .named:
            kind(of: name) == nil ? .named(name) : .shadowedPrelude(name)
        // An array is named by its count and its element's name.
        case .array(let count, let element):
            .named("[\(count) of \(typeName(of: element))]")
        // A pointer is named by its pointee's name.
        case .pointer(let pointee):
            .named("*\(typeName(of: pointee))")
        }
    }

    /// The type that `type` names, written in a body of the type `owner` where there is one, which `Self` names,
    /// or nil where its declaration failed, or after reporting a name that names no type, or an array or a pointer that
    /// can't be.
    func resolve(
        _ type: borrowing TypeExpr,
        insideBodyOf owner: borrowing RayoType?,
        reporting errors: borrowing some ErrorReporter,
    ) -> RayoType? {
        switch type {
        // `()` is Void.
        case .void:
            .void
        // `Self` names the type whose body it is written in.
        case .named(Keyword.Self.rawValue, let range):
            resolveSelf(insideBodyOf: owner, at: range, reporting: errors)
        // A name names one of the module's types, or one of the prelude's types that no function shadows.
        case .named(let name, let range):
            resolve(named: name, at: range, insideBodyOf: owner, reporting: errors)
        // An array holds values of its element's type.
        case .array(let count, let element, let range):
            resolveArray(of: count, element, at: range, insideBodyOf: owner, reporting: errors)
        // A pointer holds the address of a value of its pointee's type.
        case .pointer(let pointee, _):
            resolvePointer(to: pointee, insideBodyOf: owner, reporting: errors)
        }
    }

    /// The type `owner`, which `Self`, written at `range`, names in its body, or nil after reporting `Self` outside
    /// every type's body. One that can't be laid out names no type.
    private func resolveSelf(
        insideBodyOf owner: borrowing RayoType?,
        at range: borrowing SourceLocation,
        reporting errors: borrowing some ErrorReporter,
    ) -> RayoType? {
        // Only a type's body has a `Self`.
        guard let owner = copy owner else {
            errors.report(.selfOutsideType, at: copy range)
            return nil
        }

        // It means that type, whatever else has the type's name. One that failed was reported there.
        if case .named(.structure(let id)) = owner, types.hasFailed(id) {
            return nil
        }
        return owner
    }

    /// The array of `count` values of the type `element` names, which the source writes at `range`, or nil after
    /// reporting an element type that names no type or names Void, or an array whose size in bytes doesn't fit in
    /// an Int.
    private func resolveArray(
        of count: borrowing UInt64,
        _ element: borrowing TypeExpr,
        at range: borrowing SourceLocation,
        insideBodyOf owner: borrowing RayoType?,
        reporting errors: borrowing some ErrorReporter,
    ) -> RayoType? {
        // An element type that names no type was reported.
        guard let elementType = resolve(element, insideBodyOf: owner, reporting: errors) else {
            return nil
        }

        // No element holds a Void value.
        guard elementType != .void else {
            errors.report(.voidElement(type: typeName(of: .void)), at: element.location)
            return nil
        }

        // The array's size in bytes limits its count, so elements that take no memory may have any count.
        let array = RayoType.array(count: copy count, element: elementType)
        guard types.admits(array) else {
            errors.report(.arrayTooLarge, at: copy range)
            return nil
        }
        return array
    }

    /// The pointer to a value of the type `pointee` names, or nil after reporting a pointee type that names no type or
    /// names Void.
    private func resolvePointer(
        to pointee: borrowing TypeExpr,
        insideBodyOf owner: borrowing RayoType?,
        reporting errors: borrowing some ErrorReporter,
    ) -> RayoType? {
        // A pointee type that names no type was reported.
        guard let pointeeType = resolve(pointee, insideBodyOf: owner, reporting: errors) else {
            return nil
        }

        // No value of Void lies at an address.
        guard pointeeType != .void else {
            errors.report(.voidPointee(type: typeName(of: .void)), at: pointee.location)
            return nil
        }
        return .pointer(pointeeType)
    }

    /// Resolves `name`, written at `range` in a body of the type `owner` where there is one, as
    /// `resolve(named:at:reporting:)` does, unless that body declares a type of the name, which was reported there.
    private func resolve(
        named name: borrowing String,
        at range: borrowing SourceLocation,
        insideBodyOf owner: borrowing RayoType?,
        reporting errors: borrowing some ErrorReporter,
    ) -> RayoType? {
        // The name may mean the type that a body of the owner declares, whatever else has it.
        if let owner = copy owner, types.isRefused(name, inBodyOf: owner) {
            return nil
        }
        return resolve(named: name, at: range, reporting: errors)
    }

    /// Resolves `name` to one of the module's types or one of the prelude's types that no function shadows. Returns nil
    /// where its declaration failed, or after reporting that `name`, written at `range`, names neither.
    private func resolve(
        named name: borrowing String,
        at range: borrowing SourceLocation,
        reporting errors: borrowing some ErrorReporter,
    ) -> RayoType? {
        // A type of the module shadows the prelude's type of its name. One that failed was reported there.
        if types.isDeclared(name) {
            return types.hasFailed(named: name) ? nil : types.type(named: name)
        }

        // A function shadows it too, though it names no type. The module's names are known before any is declared, so
        // a field's type is shadowed even by a function declared after it.
        guard let resolved = preludeType(named: name) else {
            errors.report(.notAType(name: copy name), at: copy range)
            return nil
        }
        return resolved
    }
}
