/// Compiles one Rayo source file at a time.
public enum Compiler {
    /// Reads the source and writes any requested object code through the same file system.
    public static func run(
        _ invocation: borrowing CompilerInvocation, files: inout some FileSystem & ~Copyable,
    ) -> CompilerResult {
        // Run the stages on a stack large enough for deeply nested expressions.
        let compiled = StageThread.run { () -> CompilerResult in
            // Stop before parsing if the source is unavailable.
            guard let source = files.read(invocation.path) else {
                return .failure(.cannotRead, in: invocation.path)
            }

            // Check the diagnostics before delivering the requested output.
            return compile(consume source, for: invocation.output)
                .finish(sourcePath: invocation.path, files: &files)
        }

        // A missing result means the worker thread never started.
        return compiled ?? .failure(.cannotStartThread, in: invocation.path)
    }

    private static func compile(
        _ source: consuming [UInt8], for output: borrowing CompilerInvocation.Output,
    ) -> any CompilationResult & ~Copyable {
        // Parse the user's source file alongside the standard library prelude bundled with `rayoc`.
        let parsed = parse(consume source)

        // Run only the stages needed for this output.
        return switch output {
        case .parse: parsed
        case .check: parsed.validate()
        case .dump(.checked): parsed.checkedDump()
        case .dump(.ir): parsed.irDump()
        case .objectFile(let path, let build): parsed.objectFile(at: copy path, build: copy build)
        }
    }
}
