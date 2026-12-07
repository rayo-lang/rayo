import RayoCheckedProgram
import RayoDiagnostics
import RayoIR
import RayoSema
import RayoSemaTestSupport
import RayoSource
import RayoSyntax
import SnapshotTesting
import Testing

/// The diagnostics of a test's source that the parser or the checker rejected.
struct RejectedSource: Error {
    let diagnostics: [Diagnostic]
}

/// Parses `source`, checks it where it sees `prelude` in place of std's, and lowers it, throwing a `RejectedSource`
/// where the parser or the checker rejects it.
func lowered(_ source: String, seeing prelude: SourceFile = emptyPrelude) throws(RejectedSource) -> IRProgram {
    let (file, syntaxErrors) = Parser.parse(source)
    guard syntaxErrors.isEmpty else { throw RejectedSource(diagnostics: syntaxErrors) }

    let (program, checkErrors, _) = Checker.check(file, seeing: prelude, for: .host)
    guard checkErrors.isEmpty else { throw RejectedSource(diagnostics: checkErrors) }

    return Lowering.lower(program)
}

/// Lowers `source`, which sees `prelude` in place of std's, and expects the IR's text to be the snapshot `name.ir`, to
/// read back as IR that prints as the same text, and to keep the rules of the IR that lowering gives.
///
/// The text names each function by its name and leaves out the ID of each function checking dropped, so the IR it
/// reads back as may number the functions apart from lowering's, and only its text is the same.
func expectLowering(
    of source: String, toMatch name: String, seeing prelude: SourceFile = emptyPrelude,
    sourceLocation: Testing.SourceLocation = #_sourceLocation,
) throws {
    let program = try lowered(source, seeing: prelude)
    let text = IRPrinter.text(of: program)
    Snapshot("\(name).ir").expect(text, sourceLocation: sourceLocation)
    #expect(IRPrinter.text(of: try IRParser.program(from: text)) == text, sourceLocation: sourceLocation)
    #expect(IRVerifier.verify(program, from: .lowering) == nil, sourceLocation: sourceLocation)
}

/// Lowers a `main` whose body is `body`, which sees `prelude` in place of std's, and expects the IR's text to be the
/// snapshot `name.ir`, to read back as IR that prints as the same text, and to keep the rules of the IR that lowering
/// gives.
func expectLowering(
    ofMain body: String, toMatch name: String, seeing prelude: SourceFile = emptyPrelude,
    sourceLocation: Testing.SourceLocation = #_sourceLocation,
) throws {
    try expectLowering(of: "func main() {\n\(body)\n}", toMatch: name, seeing: prelude, sourceLocation: sourceLocation)
}

extension IRProgram {
    /// The body of the function whose ID is at `index`.
    func body(at index: Int) -> IRBody {
        // A test asks only for the body of a function its source writes, which has one.
        guard let body = bodies[FunctionID(index: index)] else { preconditionFailure("function \(index) has no body") }
        return body
    }
}
