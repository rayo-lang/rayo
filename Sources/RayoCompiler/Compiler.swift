import RayoDiagnostics
import RayoLLVM

/// The `rayoc` command-line compiler for a single Rayo source file.
public enum Compiler {
    package static let usage = """
        usage: rayoc --parse [--] <file>
               rayoc --check [--] <file>
               rayoc --emit=checked|ir [--] <file>
               rayoc [--debug | --release] -o <object file> [--] <file>

        options:
          --parse         parse the file and report its syntax errors, checking nothing and writing nothing
          --check         check the file and report its errors and warnings, writing nothing
          --emit=checked  check the file, and print its checked program
          --emit=ir       check the file, and print its Rayo IR
          -o              compile the file to object code for the host, and write it to the object file
          --              end the options, so that the file may be named like one

        build modes, with -o:
          --debug         integer overflow panics, and the object code isn't optimised
          --release       integer overflow wraps, and the object code is optimised; a compile that names no mode
                          is a release compile

        """

    /// Runs `rayoc` with `arguments`, which exclude the program's name. It reads the source file through
    /// `readFile`, which returns nil for a file it can't read, and writes the object file through `writeFile`,
    /// which returns whether it wrote it.
    public static func run(
        _ arguments: borrowing [String], readFile: borrowing (String) -> [UInt8]?,
        writeFile: borrowing (String, [UInt8]) -> Bool,
    ) -> CompilerResult {
        // Read what the arguments ask for. Arguments that ask for no compile are reported with how to use rayoc.
        guard let invocation = CompilerInvocation(arguments: arguments) else {
            return CompilerResult(exitCode: 2, errors: usage)
        }
        return run(invocation, readFile: readFile, writeFile: writeFile)
    }

    /// Compile the requested source using the same file system for input and output.
    public static func run(
        _ invocation: borrowing CompilerInvocation,
        files: inout some FileSystem & ~Copyable,
    ) -> CompilerResult {
        run(
            invocation,
            readFile: { files.read($0) },
            writeFile: { files.write($1, to: $0) },
        )
    }

    private static func run(
        _ invocation: borrowing CompilerInvocation,
        readFile: borrowing (String) -> [UInt8]?,
        writeFile: borrowing (String, [UInt8]) -> Bool,
    ) -> CompilerResult {
        // Compile the file as the arguments ask, on a thread whose stack lets every stage recurse through the deepest
        // expression the parser accepts.
        let compiled = StageThread.run {
            result(compiling: invocation.path, writeFile: writeFile) { () throws(CompilationError) in
                try compile(invocation, readFile: readFile)
            }
        }
        return compiled ?? result(of: .cannotStartThread, in: invocation.path, warnings: [])
    }

    /// Parse the source and run the stages required by the selected output.
    private static func compile(
        _ invocation: borrowing CompilerInvocation, readFile: borrowing (String) -> [UInt8]?,
    ) throws(CompilationError) -> any CompilationResult & ~Copyable {
        let parsed = try parse(invocation.path, readFile: readFile)
        return switch invocation.output {
        case .parse: parsed
        case .check: parsed.validate()
        case .dump(.checked): parsed.checkedDump()
        case .dump(.ir): parsed.irDump()
        case .objectFile(let path, let build): parsed.objectFile(at: copy path, build: copy build)
        }
    }

    /// Only a successful compile may print a dump or write an object file.
    static func result(
        compiling path: borrowing String, writeFile: borrowing (String, [UInt8]) -> Bool,
        _ compile: borrowing () throws(CompilationError) -> any CompilationResult & ~Copyable,
    ) -> CompilerResult {
        var diagnostics: [Diagnostic] = []
        do {
            let output = try compile().accepted(reporting: &diagnostics)
            let warnings = diagnostics.inSourceOrder
            var result = CompilerResult(exitCode: 0, errors: shown(warnings, in: path), diagnostics: consume warnings)
            try output.deliver(to: &result, sourcePath: path, writeFile: writeFile)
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
