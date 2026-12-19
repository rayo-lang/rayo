import RayoSema

/// Parsing reports diagnostics without printing a syntax tree.
extension ParsedModule: CompilerOutput {
    func deliver(
        to result: inout CompilerResult,
        files: inout some FileSystem & ~Copyable,
    ) {}
}
