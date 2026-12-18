import RayoSyntax

/// The syntax trees for the user's source file and the standard library prelude embedded in `rayoc`.
struct ParsedProgram {
    let file: SourceFile
    let prelude: SourceFile
}
