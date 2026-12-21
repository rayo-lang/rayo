import RayoSource
import RayoSyntax

/// Compiles a set of source files as one module.
public enum Compiler {
    // A nested call can use about 40 KiB per level. Reserve 64 KiB to leave room for other frames.
    private static let stackSize = NestingKind.expression.maximumDepth * (64 << 10)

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

            // Deliver output only after checking the diagnostics.
            return compile(consume sources, paths: paths, for: invocation)
                .finish(paths: paths, files: &files)
        }

        // Report startup failure through the same result as compilation failures.
        return compiled ?? .failure(.cannotStartCompilation, in: paths)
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
