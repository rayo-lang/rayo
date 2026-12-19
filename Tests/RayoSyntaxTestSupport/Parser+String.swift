import RayoDiagnostics
import RayoSyntax

extension Parser {
    /// Parse a test fixture whose Swift string guarantees valid UTF-8.
    package static func parse(_ source: borrowing String) -> (file: SourceFile, diagnostics: [Diagnostic]) {
        let (file, diagnostics) = parse(Array(source.utf8))
        guard let file else {
            preconditionFailure("a Swift string always provides valid UTF-8")
        }
        return (file, diagnostics)
    }
}
