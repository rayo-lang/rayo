/// Stops the current parse after the parser records a syntax error.
struct ParseFailure: Error {}

/// Preserves what the parser could tell of a declaration that failed.
struct DeclarationFailure: Error {
    /// The declaration to keep in the tree, or nil where the source declares nothing the parser recognizes.
    var declaration: DeclarationKind?
}

/// Preserves what the parser could read of a top-level item that failed.
enum FileItemFailure: Error {
    case declaration(DeclarationFailure)
    /// The items of all the branches of a `static if`.
    case staticIf([FileItem])
}

/// Preserves binding names so later statements can still refer to them.
struct StatementFailure: Error {
    var boundNames: [String] = []
}
