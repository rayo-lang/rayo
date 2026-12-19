import RayoDiagnostics

/// Compiles one Rayo source file at a time.
public enum Compiler {
    /// Reads the source and writes any requested object code through the same file system.
    public static func run(
        _ invocation: borrowing CompilerInvocation, files: inout some FileSystem & ~Copyable,
    ) -> CompilerResult {
        // Each stage needs enough stack for the deepest expression the parser accepts.
        let compiled = StageThread.run {
            result(compiling: invocation.path, files: &files) { source in
                compile(source, for: invocation.output)
            }
        }
        return compiled ?? result(of: .cannotStartThread, in: invocation.path, warnings: [])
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

    /// Only a successful compile may print a dump or write an object file.
    static func result(
        compiling path: borrowing String, files: inout some FileSystem & ~Copyable,
        _ compile: borrowing (consuming [UInt8]) -> any CompilationResult & ~Copyable,
    ) -> CompilerResult {
        var diagnostics: [Diagnostic] = []
        do throws(CompilationError) {
            guard let source = files.read(path) else { throw .cannotRead(copy path) }
            let output = try compile(consume source).accepted(reporting: &diagnostics)
            let warnings = diagnostics.inSourceOrder
            var result = CompilerResult(exitCode: 0, errors: shown(warnings, in: path), diagnostics: consume warnings)
            try output.deliver(to: &result, sourcePath: path, files: &files)
            return consume result
        } catch {
            return result(of: consume error, in: path, warnings: diagnostics.inSourceOrder)
        }
    }

    /// Show warnings before the failure that stopped the compiler.
    private static func result(
        of error: consuming CompilationError, in path: borrowing String, warnings: consuming [Diagnostic],
    ) -> CompilerResult {
        let message: String
        switch consume error {
        case .rejected(let diagnostics):
            return CompilerResult(exitCode: 1, errors: shown(diagnostics, in: path), diagnostics: consume diagnostics)
        case .cannotStartThread: message = "can't start a thread to compile on"
        case .cannotRead(let file): message = "can't read '\(file)'"
        case .cannotWrite(let file): message = "can't write '\(file)'"
        case .emissionFailed(let reason): message = "internal error: \(reason)"
        }
        return CompilerResult(exitCode: 1, errors: shown(warnings, in: path) + "rayoc: \(message)\n",
                              diagnostics: consume warnings)
    }

    /// `diagnostics` of a compile of the file at `path`, as `rayoc` shows them: a line for each, at its place in its
    /// own file, that file or std's prelude, and after it a line for each place it labels.
    private static func shown(_ diagnostics: borrowing [Diagnostic], in path: borrowing String) -> String {
        let paths = sourcePaths(compiling: path)
        return diagnostics.flatMap { $0.lines(in: paths) }.map { "\($0)\n" }.joined()
    }
}
