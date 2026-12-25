import RayoSource

/// The command can finish at any stage that provides an output.
protocol CompilationResult: ~Copyable {
    consuming func finish(
        paths: borrowing SourcePaths,
        files: inout some FileSystem & ~Copyable,
    ) -> CompilerResult
}
