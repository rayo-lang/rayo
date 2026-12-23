/// Stops the current parse after the parser records a syntax error.
struct ParseFailure: Error {}

/// Preserves what the parser could tell of a declaration that failed.
struct DeclarationFailure: Error {
    /// The declaration to keep in the tree, or nil where the source declares nothing the parser recognizes.
    var declaration: FailedDecl?
}

/// Preserves binding names so later statements can still refer to them.
struct StatementFailure: Error {
    var boundNames: [String] = []
}
