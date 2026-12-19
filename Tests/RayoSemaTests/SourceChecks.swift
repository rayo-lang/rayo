import RayoDiagnostics
import RayoSema
import RayoSemaTestSupport
import RayoSyntax
import RayoSyntaxTestSupport

/// The codes of the errors and warnings that checking `source` for `target` reports.
func errors(_ source: String, for target: Target = .host) -> [ErrorCode] {
    diagnostics(source, for: target).map(\.code)
}

/// The source text each of `diagnostics` covers in `source`.
func coveredText(_ diagnostics: [Diagnostic], in source: String) -> [String] {
    let bytes = Array(source.utf8)
    return diagnostics.map { diagnostic in
        guard let range = diagnostic.range else {
            preconditionFailure("semantic errors refer to a source location")
        }
        return String(decoding: bytes[range.start.offset..<range.end.offset], as: UTF8.self)
    }
}

/// The errors and warnings that parsing `source` and checking its syntax tree for `target`, beside `prelude` in place
/// of std's, report, in source order. The checker takes the tree as the parser leaves it, with what failed to parse
/// marked, as the pipeline gives it.
func diagnostics(
    _ source: String, besidePrelude prelude: SourceFile = standInPrelude, for target: Target = .host,
) -> [Diagnostic] {
    let (file, syntaxErrors) = Parser.parse(source)
    let checked = Checker.check(.init([file]), seeing: .init([prelude], named: .std), for: target)
    return (syntaxErrors + checked.diagnostics).inSourceOrder
}

/// The errors and warnings that `body`, as `main`'s body, reports, each as its position, code and message.
func errorLines(inMain body: String) -> [String] {
    diagnostics(mainSource(body)).map(\.description)
}

/// The errors and warnings that `body`, as `main`'s body beside `declarations`, reports, each as its position, code
/// and message.
func errorLines(inMain body: String, beside declarations: String) -> [String] {
    diagnostics("\(mainSource(body))\n\(declarations)").map(\.description)
}

/// The codes of the errors and warnings that `body`, as `main`'s body, reports, and the text of the source each
/// covers.
func codesAndCoverage(inMain body: String) -> (codes: [ErrorCode], covered: [String]) {
    let source = mainSource(body)
    let reported = diagnostics(source)
    return (reported.map(\.code), coveredText(reported, in: source))
}

/// The source of a program whose `main` runs `body`.
func mainSource(_ body: String) -> String {
    "func main() {\n\(body)\n}"
}
