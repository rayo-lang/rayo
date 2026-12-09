import RayoCheckedProgram
import RayoDiagnostics
import RayoIR
import RayoLLVM
import RayoOwnership
import RayoSema
import RayoSource
import RayoStd
import RayoSyntax

/// The stages a compile runs, and the checks between them, each a function that takes what the stage before it
/// gives. A stage adds the errors and warnings it finds in the program to the compile's list, and throws only when
/// `rayoc` itself can't go on. `accepted(_:errors:)` alone ends a compile for the program's errors.
extension Compiler {
    /// Checks the file at `path` for `target`, beside std's `prelude`, lowers it and runs the ownership checks, adding
    /// its errors to `errors`. It gives the IR the emitter receives, or nil when the file isn't UTF-8 text.
    static func frontEnd(
        _ path: borrowing String, readFile: borrowing (String) -> [UInt8]?, prelude: borrowing [UInt8] = Std.prelude,
        for target: borrowing Target = .host, errors: inout [Diagnostic],
    ) throws(CompilationError) -> (program: IRProgram, mainMayHaveFailed: Bool)? {
        let checked = try checkedProgram(path, readFile: readFile, prelude: prelude, for: target, errors: &errors)
        guard let checked else { return nil }
        return (ir(of: checked.program, errors: &errors), checked.mainMayHaveFailed)
    }

    /// The file std's prelude is read as, which comes after the compiled file.
    static let preludeFile = SourceFileID(index: 1)

    /// The paths of the files a compile of the file at `path` reads, by their IDs: that file's, and std's prelude's.
    static func sourcePaths(compiling path: borrowing String) -> SourcePaths {
        SourcePaths([.compiled: copy path, preludeFile: Std.preludePath])
    }

    /// Parses the file at `path` and checks it for `target`, beside std's `prelude`, adding the errors of both to
    /// `errors`. It gives the checked program, with only the functions `main` reaches and without the tainted bodies,
    /// or nil when either file isn't UTF-8 text.
    static func checkedProgram(
        _ path: borrowing String, readFile: borrowing (String) -> [UInt8]?, prelude: borrowing [UInt8] = Std.prelude,
        for target: borrowing Target = .host, errors: inout [Diagnostic],
    ) throws(CompilationError) -> (program: CheckedProgram, mainMayHaveFailed: Bool)? {
        let trees = try syntaxTrees(path, readFile: readFile, prelude: prelude, errors: &errors)
        guard let trees else { return nil }
        return checked(trees.file, seeing: trees.prelude, for: target, errors: &errors)
    }

    /// Parses the file at `path` and std's `prelude`, adding the syntax errors of both to `errors`. It gives their
    /// syntax trees, or nil when either file isn't UTF-8 text.
    static func syntaxTrees(
        _ path: borrowing String, readFile: borrowing (String) -> [UInt8]?, prelude: borrowing [UInt8] = Std.prelude,
        errors: inout [Diagnostic],
    ) throws(CompilationError) -> (file: SourceFile, prelude: SourceFile)? {
        let source = try source(at: path, readFile: readFile)
        let tree = syntaxTree(of: consume source, in: .compiled, errors: &errors)
        let preludeTree = syntaxTree(of: copy prelude, in: preludeFile, errors: &errors)
        guard let tree, let preludeTree else { return nil }
        return (tree, preludeTree)
    }

    /// Lowers `checked` to Rayo IR, and runs the ownership checks on it, adding their errors to `errors`. It gives the
    /// IR the emitter receives, without the bodies of the functions a check found failed.
    static func ir(of checked: borrowing CheckedProgram, errors: inout [Diagnostic]) -> IRProgram {
        owned(Lowering.lower(checked), errors: &errors)
    }

    /// The bytes of the source file at `path`, which `readFile` reads. A file it can't read stops the compile.
    private static func source(
        at path: borrowing String, readFile: borrowing (String) -> [UInt8]?,
    ) throws(CompilationError) -> [UInt8] {
        // A file that can't be read leaves nothing to compile.
        guard let source = readFile(path) else { throw .failed("can't read '\(path)'") }
        return source
    }

    /// Parses `source`, read as `file`, into its syntax tree, and adds its syntax errors to `errors`. The tree keeps
    /// what failed to parse, so the stages after this one check the rest; a source that isn't UTF-8 makes no tree.
    private static func syntaxTree(
        of source: consuming [UInt8], in file: borrowing SourceFileID, errors: inout [Diagnostic],
    ) -> SourceFile? {
        let (tree, diagnostics) = Parser.parse(consume source, in: file)
        errors += diagnostics
        return tree
    }

    /// Checks `file` for `target`, where it sees `prelude`, adding the errors of both to `errors`. The program it gives
    /// holds only the functions `main` reaches, and no body for a function whose body is tainted, so the stages after
    /// this one skip both.
    private static func checked(
        _ file: borrowing SourceFile, seeing prelude: borrowing SourceFile, for target: borrowing Target,
        errors: inout [Diagnostic],
    ) -> (program: CheckedProgram, mainMayHaveFailed: Bool) {
        let checked = Checker.check(file, seeing: prelude, for: target)
        errors += checked.diagnostics
        return (checked.program, checked.mainMayHaveFailed)
    }

    /// Runs the ownership checks on `program`, adding their errors to `errors`, and gives the program with the end of
    /// each access and the retirement of each local written in, without the bodies of the functions a check found
    /// failed.
    private static func owned(_ program: borrowing IRProgram, errors: inout [Diagnostic]) -> IRProgram {
        let (owned, found) = OwnershipChecker.check(program)
        errors += found.values.joined()
        return owned
    }

    /// The executable that `program` makes, when it has a `main`, which an executable starts at. A library, which has
    /// none, makes none, and is reported in `errors` unless a function that failed to parse may have been its `main`,
    /// as `mainMayHaveFailed` says.
    static func executable(
        of program: consuming IRProgram, mainMayHaveFailed: borrowing Bool, errors: inout [Diagnostic],
    ) -> IRExecutable? {
        guard let executable = IRExecutable(consume program) else {
            // A function that failed to parse may have been the `main`, so its absence isn't reported. A library is
            // reported at the start of its file, since no line of it is wrong.
            if !mainMayHaveFailed {
                let start = SourceLocation(line: 1, column: 1, offset: 0)
                errors.append(Diagnostic(.noMain, at: SourceRange(start, start)))
            }
            return nil
        }
        return executable
    }

    /// `value`, unless `errors` hold an error, which ends the compile with every error and warning in `errors`, in
    /// source order. A stage gives nil only when the program has errors, so a nil `value` ends the compile too.
    static func accepted<Value>(
        _ value: consuming Value?, errors: borrowing [Diagnostic],
    ) throws(CompilationError) -> Value {
        let endsCompile = errors.contains { $0.severity == .error }
        guard !endsCompile, let value else { throw .rejected(errors.inSourceOrder) }
        return value
    }

    /// The object code for the host that `executable` compiles to, as a build of the source at `sourcePath`, beside
    /// std's prelude.
    static func objectCode(
        of executable: borrowing IRExecutable, build: borrowing Build, sourcePath: borrowing String,
    ) throws(CompilationError) -> [UInt8] {
        do {
            return try LLVMEmitter.objectCode(for: executable, sourcePaths: sourcePaths(compiling: sourcePath),
                                              build: build)
        } catch {
            // LLVM fails only through a fault in rayoc or in LLVM, never one in the program.
            throw .failed("internal error: \(error.message)")
        }
    }

    /// Writes `objectCode` to the file at `path` through `writeFile`, which returns whether it could.
    static func write(
        _ objectCode: borrowing [UInt8], to path: borrowing String, writeFile: borrowing (String, [UInt8]) -> Bool,
    ) throws(CompilationError) {
        // A file that can't be written leaves the compile without its result.
        guard writeFile(path, objectCode) else { throw .failed("can't write '\(path)'") }
    }
}
