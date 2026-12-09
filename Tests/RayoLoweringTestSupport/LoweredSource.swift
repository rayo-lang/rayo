public import RayoIR
internal import RayoSema
public import RayoSemaTestSupport
public import RayoSyntax

/// Parses `source`, checks it where it sees `prelude` in place of std's, and lowers it, throwing a `RejectedSource`
/// where the parser or the checker rejects it.
public func lowered(
    _ source: String, seeing prelude: SourceFile = emptyPrelude,
) throws(RejectedSource) -> IRProgram {
    let (file, syntaxErrors) = Parser.parse(source)
    guard syntaxErrors.isEmpty else { throw RejectedSource(diagnostics: syntaxErrors) }

    let (program, checkErrors, _) = Checker.check(file, seeing: prelude, for: .host)
    guard checkErrors.isEmpty else { throw RejectedSource(diagnostics: checkErrors) }

    return Lowering.lower(program)
}
