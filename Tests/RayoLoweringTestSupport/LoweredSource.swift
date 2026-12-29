public import RayoIR
public import RayoSema
public import RayoSemaTestSupport
public import RayoSyntax
internal import RayoSyntaxTestSupport

/// Parses `source`, checks it for `target` where it sees `prelude` in place of std's, and lowers it, throwing a
/// `RejectedSource` where the parser or the checker rejects it.
public func lowered(
    _ source: String,
    seeing prelude: ParsedFile = emptyPrelude,
    for target: Target = .host,
) throws(RejectedSource) -> IRModule {
    let (file, syntaxErrors) = parseSource(source)
    guard syntaxErrors.isEmpty else { throw RejectedSource(diagnostics: syntaxErrors) }

    let (program, checkErrors) = Checker.check(.init([file]), seeing: .init([prelude], named: .std), for: target)
    guard checkErrors.isEmpty else { throw RejectedSource(diagnostics: checkErrors) }

    return Lowering.lower(program.withoutUnreachedFunctions())
}
