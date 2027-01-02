import RayoCheckedModule
import RayoSyntax

/// A module whose types are declared and laid out, and whose functions aren't declared yet. Another module's types may
/// hold these, so each module's types come before those of a module that sees them.
struct DeclaredTypes {
    let module: ParsedModule
    /// The machine the module is compiled for, which decides the branch each `static if` takes.
    let target: Target
    /// The errors found so far, which the checks of the module's functions add to.
    let errors = ErrorList()
    /// The module's declarations that the target keeps, and those of each `static if` that failed.
    let topLevel: TopLevelDeclarations
    /// The ID of the type that each declaration the target keeps declares, nil for one that declares none or failed.
    let ids: [TypeID?]
    /// The module's extensions, with the types that they add members to.
    let extensions: ExtendedTypes
    /// Finds the types that the module's signatures and bodies write.
    let resolver: TypeResolver<NamedTypes>

    /// Declares every type of `module`, which sees the types of `prelude`, and numbers its own after them. Every
    /// type's name is declared before any type is laid out, since a field's type may name a type declared further
    /// down the module.
    init(
        of module: consuming ParsedModule,
        beside prelude: consuming NamedTypes = .none,
        for target: consuming Target,
    ) {
        // Collect declarations from all source files in a single namespace.
        topLevel = TopLevelDeclarations(of: module.files.flatMap(\.items), for: copy target, reporting: errors)

        // Kept declarations come first, so they give a name its kind before a declaration in a failed `static if` does.
        let names = TopLevelNames(of: topLevel.kept, besides: topLevel.unresolved)

        // Declare the types' names, numbered after the prelude's types.
        let nameChecker = TypeNameChecker(
            errors: errors,
            names: names,
            module: module.name,
            firstIndex: prelude.table.nextIndex,
        )
        let (typeNames, ids) = nameChecker.declare(topLevel)

        // A type that an extension's body declares is refused there, as in a type's body, before any header names it.
        let named = TypeResolver(names: names, for: copy target, among: typeNames, beside: prelude)
        let written = named.finding(among: ExtendedTypes.refusingTypes(inExtensionsOf: topLevel, among: named))

        // Lay the types out, and find those that the extensions add to.
        let types = StructChecker(errors: errors, resolver: written).layOut(topLevel.kept, withIDs: ids)
        resolver = written.finding(among: types)
        extensions = ExtendedTypes(in: topLevel, among: resolver, reporting: errors)

        // Keep what declaring the functions reads.
        self.ids = ids
        self.module = module
        self.target = target
    }

    /// The module's named types.
    var types: NamedTypes { resolver.types }
}
