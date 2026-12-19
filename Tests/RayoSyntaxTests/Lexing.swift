import RayoDiagnostics
import Testing
import RayoSyntax

extension Lexer {
    /// Tokenize a test fixture whose Swift string guarantees valid UTF-8.
    static func tokenize(_ source: borrowing String) -> (tokens: [Token], diagnostics: [Diagnostic]) {
        let (tokens, diagnostics) = tokenize(Array(source.utf8))
        guard let tokens else {
            preconditionFailure("a Swift string always provides valid UTF-8")
        }
        return (tokens, diagnostics)
    }
}

/// The tokens of `source`, written as the source spells them, with `⏎` for a newline that ends a statement.
func tokens(_ source: String) -> [String] {
    let (tokens, diagnostics) = Lexer.tokenize(source)
    #expect(diagnostics.map(\.code) == [])
    return tokens.dropLast().map { $0.kind == .newline ? "⏎" : $0.description }
}
