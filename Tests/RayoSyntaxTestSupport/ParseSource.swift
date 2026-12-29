import RayoDiagnostics
import RayoSource
import RayoSyntax

/// Parses a test fixture whose braces pair, so that it has a tree. Its Swift string guarantees valid UTF-8.
package func parseSource(_ text: borrowing String) -> (file: ParsedFile, diagnostics: [Diagnostic]) {
    let (file, diagnostics) = SourceFile(bytes: Array(text.utf8)).parse()
    guard let file else {
        preconditionFailure("only a file whose braces pair has a tree: \(diagnostics)")
    }
    return (consume file, consume diagnostics)
}

/// The errors of a test fixture's text, whether or not its braces pair.
package func syntaxErrors(in text: borrowing String) -> [Diagnostic] {
    SourceFile(bytes: Array(text.utf8)).parse().diagnostics
}
