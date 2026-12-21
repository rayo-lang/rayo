/// Stops the current parse after the parser records a syntax error.
struct ParseFailure: Error {}

/// Preserves the name and parts of a declaration the parser could read before an error.
struct DeclarationFailure: Error {
    var parts: FailedDeclParts?
    var identifier: Identifier?
}

/// Preserves binding names so later statements can still refer to them.
struct StatementFailure: Error {
    var boundNames: [String] = []
}
