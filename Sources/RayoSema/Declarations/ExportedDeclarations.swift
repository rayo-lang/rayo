import RayoCheckedModule

/// The functions that a checked module gives the modules that see it, and the members of its types, each with its
/// result type known.
struct ExportedDeclarations {
    /// The functions that a call reaches by their names. One that failed is left out, since no call can use it.
    let functions: [Signature]
    /// What the body of each struct and enum declares.
    let members: [StructID: DeclaredMembers]
    /// The primary initializer of each struct that can be laid out.
    let primaryInitializers: [StructID: Signature]
    /// The C functions, by name. A module that sees them may declare one again only with the same types.
    let cFunctions: [String: CFunction]

    /// No declarations, which a module sees where it has no prelude.
    static var none: ExportedDeclarations {
        ExportedDeclarations(functions: [], members: [:], primaryInitializers: [:], cFunctions: [:])
    }
}
