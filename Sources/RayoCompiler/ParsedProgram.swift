import RayoSyntax

/// The two syntax trees the checker reads together.
struct ParsedProgram {
    let file: SourceFile
    let prelude: SourceFile
}
