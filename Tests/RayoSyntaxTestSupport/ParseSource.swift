import RayoDiagnostics
import RayoSource
import RayoSyntax

/// Parses a test fixture whose Swift string guarantees valid UTF-8.
package func parseSource(_ text: borrowing String) -> (file: ParsedFile, diagnostics: [Diagnostic]) {
    let source = SourceFile(bytes: Array(text.utf8))
    let (file, diagnostics) = source.parse()
    guard let file else {
        preconditionFailure("a Swift string always provides valid UTF-8")
    }
    return (consume file, consume diagnostics)
}
