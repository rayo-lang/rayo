import RayoDiagnostics
import RayoSource
import Testing
import RayoSyntax

/// Tokenizes a test fixture whose Swift string guarantees valid UTF-8.
func tokenize(_ text: borrowing String) -> (tokens: [Token], diagnostics: [Diagnostic]) {
    let source = SourceFile(bytes: Array(text.utf8))
    let (file, diagnostics) = source.tokenize()
    guard let file else {
        preconditionFailure("a Swift string always provides valid UTF-8")
    }
    return (file.tokens, consume diagnostics)
}

/// The tokens of `source`, written as the source spells them, with `⏎` for a newline that ends a statement.
func tokens(_ source: String) -> [String] {
    let (tokens, diagnostics) = tokenize(source)
    #expect(diagnostics.map(\.code) == [])
    return tokens.dropLast().map { $0.kind == .newline ? "⏎" : $0.description }
}
