import RayoSource
import RayoSyntax

/// Compiles a set of source files as one module.
public enum Compiler {
    // Every stage recurses only through code and types that nest, which have limits. The largest level of code found
    // takes 52 KiB: an element at a pointer, in a debug build on macOS. The rest leaves room for types and for other
    // platforms, and costs nothing, since the stack is reserved and not committed.
    private static let stackSize = NestingKind.expression.maximumDepth * (128 << 10)

    /// Reads the inputs and writes any requested object code through the same file system.
    public static func run(
        _ invocation: borrowing CompilerInvocation,
        files: inout some FileSystem & ~Copyable,
    ) -> CompilerResult {
        // Use the same file IDs for diagnostics and object code.
        let paths = sourcePaths(compiling: invocation.paths)

        // Run the stages on a stack large enough for deeply nested expressions.
        let compiled = Thread.run(stackSize: stackSize) { () -> CompilerResult in
            // Keep the inputs in file ID order.
            var sources: [[UInt8]] = []
            for path in invocation.paths {
                guard let bytes = files.read(path) else {
                    return .failure(.cannotRead(path), in: paths)
                }
                sources.append(bytes)
            }

            // Refuse an output that would replace a source, whatever the module holds.
            if let error = overwriteError(for: invocation, files: &files) {
                return .failure(error, in: paths)
            }

            // Deliver output only after checking the diagnostics.
            return compile(consume sources, paths: paths, for: invocation)
                .finish(paths: paths, files: &files)
        }

        // Report startup failure through the same result as compilation failures.
        return compiled ?? .failure(.cannotStartCompilation, in: paths)
    }

    /// Returns the error for an object file whose path leads to one of the sources, or nil where none does.
    private static func overwriteError(
        for invocation: borrowing CompilerInvocation,
        files: inout some FileSystem & ~Copyable,
    ) -> CompilationError? {
        // Only object code is written to a file.
        guard case .objectFile(let output, _) = invocation.output else {
            return nil
        }

        // Compare the files themselves, since one file can have many paths.
        for source in invocation.paths where files.isSameFile(output, as: source) {
            return .outputIsSource(output: output, source: source)
        }
        return nil
    }

    private static func compile(
        _ sources: consuming [[UInt8]],
        paths: borrowing SourcePaths,
        for invocation: borrowing CompilerInvocation,
    ) -> any CompilationResult & ~Copyable {
        // Parse all files into one module.
        let parsed = parse(consume sources, named: invocation.moduleName)
        let kind = invocation.product

        // Run only the stages needed for this output.
        return switch invocation.output {
        case .parse:
            parsed
        case .check:
            parsed.validate(as: kind)
        case .dump(.checked):
            parsed.checkedDump(as: kind)
        case .dump(.ir):
            parsed.irDump(as: kind)
        case .objectFile(let path, let build):
            parsed.objectFile(at: copy path, build: build, as: kind ?? .executable, paths: paths)
        }
    }
}
