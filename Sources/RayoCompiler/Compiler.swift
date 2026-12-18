/// Compiles one Rayo source file at a time.
public enum Compiler {
    /// Reads the source and writes any requested object code through the same file system.
    public static func run(
        _ invocation: borrowing CompilerInvocation, files: inout some FileSystem & ~Copyable,
    ) -> CompilerResult {
        // Each stage needs enough stack for the deepest expression the parser accepts.
        let compiled = StageThread.run { () -> CompilerResult in
            guard let source = files.read(invocation.path) else {
                return .failure(.cannotRead, in: invocation.path)
            }
            return compile(consume source, for: invocation.output)
                .finish(sourcePath: invocation.path, files: &files)
        }
        return compiled ?? .failure(.cannotStartThread, in: invocation.path)
    }

    /// Parse the source and run the stages required by the selected output.
    private static func compile(
        _ source: consuming [UInt8], for output: borrowing CompilerInvocation.Output,
    ) -> any CompilationResult & ~Copyable {
        let parsed = parse(consume source)
        return switch output {
        case .parse: parsed
        case .check: parsed.validate()
        case .dump(.checked): parsed.checkedDump()
        case .dump(.ir): parsed.irDump()
        case .objectFile(let path, let build): parsed.objectFile(at: copy path, build: copy build)
        }
    }
}
