import RayoCheckedProgram
import RayoDiagnostics
import RayoIR
import RayoLLVM
import RayoSyntax

/// The compiler, `rayoc`, which parses or checks a source file, prints what a stage makes of it, or compiles it to
/// object code for the host.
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
            result(compiling: invocation.path) { errors throws(CompilationError) in
                try compile(invocation, readFile: readFile, writeFile: writeFile, errors: &errors)
            }
        }
        return compiled ?? result(of: .failed("can't start a thread to compile on"), in: invocation.path, warnings: [])
    }

    /// Returns what `rayoc` gives when `compile` compiles the source file at `path`, adding the program's errors and
    /// warnings to the list it's given, and returns what `rayoc` prints to its standard output.
    static func result(
        compiling path: borrowing String, _ compile: borrowing (inout [Diagnostic]) throws(CompilationError) -> String,
    ) -> CompilerResult {
        var diagnostics: [Diagnostic] = []
        let output: String
        do {
            output = try compile(&diagnostics)
        } catch {
            // A compile that stops is reported with why.
            return result(of: consume error, in: path, warnings: diagnostics.inSourceOrder)
        }

        // A compile that runs to its end found no error, since a stop would have ended it, so it succeeds, and shows
        // the warnings it found.
        let warnings = diagnostics.inSourceOrder
        return CompilerResult(exitCode: 0, errors: shown(warnings, in: path), diagnostics: consume warnings,
                              standardOutput: consume output)
    }

    /// Parses or checks the source file `invocation` names, and writes its object code when it asks for that, adding
    /// the program's errors and warnings to `errors`. Returns what `rayoc` prints to its standard output: the dump
    /// `invocation` asks for, or nothing.
    ///
    /// Each stage skips only what an earlier stage found failed, and the compile ends on the program's errors only
    /// before it prints or writes anything. So every error that every stage finds is reported together.
    private static func compile(
        _ invocation: borrowing CompilerInvocation,
        readFile: borrowing (String) -> [UInt8]?,
        writeFile: borrowing (String, [UInt8]) -> Bool, errors: inout [Diagnostic],
    ) throws(CompilationError) -> String {
        switch invocation.output {
        case .parse:
            try parse(invocation.path, readFile: readFile, errors: &errors)
        case .check:
            try check(invocation.path, readFile: readFile, errors: &errors)
        case .dump(.checked):
            try checkedProgramText(of: invocation.path, readFile: readFile, errors: &errors)
        case .dump(.ir):
            try irText(of: invocation.path, readFile: readFile, errors: &errors)
        case .objectFile(let objectPath, let build):
            try writeObjectCode(of: invocation.path, to: objectPath, build: build, readFile: readFile,
                                writeFile: writeFile, errors: &errors)
        }
    }

    /// Parses the source file at `path`, and std's prelude beside it as every compile does, and prints nothing.
    private static func parse(
        _ path: borrowing String, readFile: borrowing (String) -> [UInt8]?, errors: inout [Diagnostic],
    ) throws(CompilationError) -> String {
        let trees = try syntaxTrees(path, readFile: readFile, errors: &errors)
        _ = try accepted(consume trees, errors: errors)
        return ""
    }

    /// Checks the source file at `path`, and prints nothing.
    private static func check(
        _ path: borrowing String, readFile: borrowing (String) -> [UInt8]?, errors: inout [Diagnostic],
    ) throws(CompilationError) -> String {
        let program = try frontEnd(path, readFile: readFile, errors: &errors)
        _ = try accepted(consume program, errors: errors)
        return ""
    }

    /// The checked program of the source file at `path`, as text, once the stages after checking accept it too.
    private static func checkedProgramText(
        of path: borrowing String, readFile: borrowing (String) -> [UInt8]?, errors: inout [Diagnostic],
    ) throws(CompilationError) -> String {
        let checked = try checkedProgram(path, readFile: readFile, errors: &errors)
        // The stages after checking run only for the errors they find, which keep the program from being printed.
        if let checked { _ = ir(of: checked.program, errors: &errors) }
        return CheckedPrinter.text(of: try accepted(consume checked, errors: errors).program)
    }

    /// The Rayo IR of the source file at `path`, as text, once it checks.
    private static func irText(
        of path: borrowing String, readFile: borrowing (String) -> [UInt8]?, errors: inout [Diagnostic],
    ) throws(CompilationError) -> String {
        let program = try frontEnd(path, readFile: readFile, errors: &errors)
        return IRPrinter.text(of: try accepted(consume program, errors: errors).program)
    }

    /// Compiles the source file at `path` as `build` asks, writes its object code to the file at `objectPath`, and
    /// prints nothing.
    private static func writeObjectCode(
        of path: borrowing String, to objectPath: borrowing String, build: borrowing Build,
        readFile: borrowing (String) -> [UInt8]?, writeFile: borrowing (String, [UInt8]) -> Bool,
        errors: inout [Diagnostic],
    ) throws(CompilationError) -> String {
        let program = try frontEnd(path, readFile: readFile, errors: &errors)
        let executable = program.flatMap {
            Self.executable(of: $0.program, mainMayHaveFailed: $0.mainMayHaveFailed, errors: &errors)
        }
        let acceptedExecutable = try accepted(consume executable, errors: errors)
        try write(objectCode(of: acceptedExecutable, build: build, sourcePath: path), to: objectPath,
                  writeFile: writeFile)
        return ""
    }

    /// Returns what `rayoc` gives when a compile of the file at `path` stops with `error`, after finding `warnings`.
    private static func result(
        of error: consuming CompilationError, in path: borrowing String, warnings: consuming [Diagnostic],
    ) -> CompilerResult {
        switch consume error {
        // Each of the program's errors and warnings is shown at its place in the file.
        case .rejected(let diagnostics):
            CompilerResult(exitCode: 1, errors: shown(diagnostics, in: path), diagnostics: consume diagnostics)
        // A reason of rayoc's own is shown as its message, after the warnings found before it.
        case .failed(let message):
            CompilerResult(exitCode: 1, errors: shown(warnings, in: path) + "rayoc: \(message)\n",
                           diagnostics: consume warnings)
        }
    }

    /// `diagnostics` of a compile of the file at `path`, as `rayoc` shows them: a line for each, at its place in its
    /// own file, that file or std's prelude, and after it a line for each place it labels.
    private static func shown(_ diagnostics: borrowing [Diagnostic], in path: borrowing String) -> String {
        let paths = sourcePaths(compiling: path)
        return diagnostics.flatMap { $0.lines(in: paths) }.map { "\($0)\n" }.joined()
    }
}
