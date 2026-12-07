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
    /// Reads the source file at `path` through `readFile`, checks it for `target`, lowers it to Rayo IR, and runs the
    /// ownership checks on the IR, adding the program's errors and warnings to `errors`. It gives the IR the emitter
    /// receives, without the bodies of the functions a stage found failed, and whether a function that failed to parse
    /// may have been the file's `main`; or nil when the file isn't UTF-8 text. The program sees `prelude`, the source
    /// of std's prelude, which `rayoc` embeds.
    static func frontEnd(
        _ path: String, readFile: (String) -> [UInt8]?, prelude: [UInt8] = Std.prelude, for target: Target = .host,
        errors: inout [Diagnostic],
    ) throws(CompilationError) -> (program: IRProgram, mainMayHaveFailed: Bool)? {
        let checked = try checkedProgram(path, readFile: readFile, prelude: prelude, for: target, errors: &errors)
        guard let checked else { return nil }
        return (try ir(of: checked.program, errors: &errors), checked.mainMayHaveFailed)
    }

    /// Reads the source file at `path` through `readFile`, parses it and checks it for `target` beside `prelude`, the
    /// source of std's prelude, adding its errors and warnings to `errors`. It gives the checked program, without the
    /// bodies of the functions that are tainted, and whether a function that failed to parse may have been the file's
    /// `main`; or nil when the file isn't UTF-8 text.
    static func checkedProgram(
        _ path: String, readFile: (String) -> [UInt8]?, prelude: [UInt8] = Std.prelude, for target: Target = .host,
        errors: inout [Diagnostic],
    ) throws(CompilationError) -> (program: CheckedProgram, mainMayHaveFailed: Bool)? {
        let source = try source(at: path, readFile: readFile)
        guard let file = syntaxTree(of: source, errors: &errors) else { return nil }
        return try checked(file, seeing: try preludeSyntaxTree(of: prelude), for: target, errors: &errors)
    }

    /// The syntax tree of `prelude`, the source of std's prelude.
    private static func preludeSyntaxTree(of prelude: [UInt8]) throws(CompilationError) -> SourceFile {
        let (file, diagnostics) = Parser.parse(prelude)
        try acceptPrelude(failing: "doesn't parse", with: diagnostics)
        guard let file else { throw .failed("internal error: std's prelude isn't UTF-8 text") }
        return file
    }

    /// Stops the compile where std's prelude, which `rayoc` embeds, has `diagnostics`: a fault in `rayoc`, never in
    /// the program, so they never show as the program's. `failure` says which stage found them.
    private static func acceptPrelude(
        failing failure: String, with diagnostics: some Collection<Diagnostic>,
    ) throws(CompilationError) {
        guard diagnostics.isEmpty else {
            throw .failed("internal error: std's prelude \(failure): \(Array(diagnostics).inSourceOrder)")
        }
    }

    /// Lowers `checked` to Rayo IR, and runs the ownership checks on it, adding their errors to `errors`. It gives the
    /// IR the emitter receives, without the bodies of the functions a check found failed, nor those of std's that the
    /// program never calls.
    static func ir(of checked: CheckedProgram, errors: inout [Diagnostic]) throws(CompilationError) -> IRProgram {
        let lowered = try verified(Lowering.lower(checked).withoutUnreachedBodies(of: .std), from: .lowering)
        // The ownership stage writes the end of each access and the retirement of each local into the IR, which is
        // verified again, since it is no longer lowering's.
        return try verified(owned(lowered, errors: &errors), from: .ownership)
    }

    /// The bytes of the source file at `path`, which `readFile` reads. A file it can't read stops the compile.
    private static func source(
        at path: String, readFile: (String) -> [UInt8]?,
    ) throws(CompilationError) -> [UInt8] {
        // A file that can't be read leaves nothing to compile.
        guard let source = readFile(path) else { throw .failed("can't read '\(path)'") }
        return source
    }

    /// Parses `source` into its syntax tree, and adds its syntax errors to `errors`. The tree keeps what failed to
    /// parse, so the stages after this one check the rest; a source that isn't UTF-8 makes no tree.
    private static func syntaxTree(of source: [UInt8], errors: inout [Diagnostic]) -> SourceFile? {
        let (file, diagnostics) = Parser.parse(source)
        errors += diagnostics
        return file
    }

    /// Checks `file` for `target`, where it sees `prelude`, and gives the program they make, and whether a function
    /// that failed to parse may have been the file's `main`, adding the file's errors and warnings to `errors`. The
    /// program holds no body for a function whose body is tainted, so the stages after this one skip it.
    private static func checked(
        _ file: SourceFile, seeing prelude: SourceFile, for target: Target, errors: inout [Diagnostic],
    ) throws(CompilationError) -> (program: CheckedProgram, mainMayHaveFailed: Bool) {
        let checked = Checker.check(file, seeing: prelude, for: target)
        try acceptPrelude(failing: "doesn't check", with: checked.preludeDiagnostics)
        errors += checked.diagnostics
        return (checked.program, checked.mainMayHaveFailed)
    }

    /// Runs the ownership checks on `program`, adding their errors to `errors`, and gives the program with the end of
    /// each access and the retirement of each local written in, without the bodies of the functions a check found
    /// failed.
    private static func owned(_ program: IRProgram, errors: inout [Diagnostic]) throws(CompilationError) -> IRProgram {
        let (owned, found) = OwnershipChecker.check(program)
        let foundInPrelude = found.filter { program.functions[$0.key].module == .std }
        try acceptPrelude(failing: "fails the ownership checks", with: foundInPrelude.values.joined())
        errors += found.values.joined()
        return owned
    }

    /// `program`, which `stage` gave, once it has passed the checks `compilerBuild` of `rayoc` runs on that stage's IR.
    static func verified(
        _ program: IRProgram, from stage: IRStage, in compilerBuild: CompilerBuild = .current,
    ) throws(CompilationError) -> IRProgram {
        // IR that breaks its rules is a fault in `rayoc`, never in the program.
        if let violation = violation(in: program, from: stage, by: compilerBuild) {
            throw .failed("internal error: \(violation)")
        }
        return program
    }

    /// The first violation in `program`, which `stage` gave, of the rules `compilerBuild` of `rayoc` checks there, or
    /// nil where it breaks none.
    private static func violation(
        in program: IRProgram, from stage: IRStage, by compilerBuild: CompilerBuild,
    ) -> IRViolation? {
        switch (compilerBuild, stage) {
        // A debug build checks every rule of each stage's IR.
        case (.debug, _):
            IRVerifier.verify(program, from: stage)

        // The emitter takes its IR's rules as given, so every build checks them, but for two. Of an access it needs
        // where it begins and not where it ends, and it never receives lowering's IR, so a release build checks
        // neither where an access ends nor lowering's IR.
        case (.release, .ownership):
            IRVerifier.verifyEmitterRules(program)
        case (.release, .lowering):
            nil
        }
    }

    /// The executable that `program` makes, when it has a `main`, which an executable starts at. A library, which has
    /// none, makes none, and is reported in `errors` unless a function that failed to parse may have been its `main`,
    /// as `mainMayHaveFailed` says.
    static func executable(
        of program: IRProgram, mainMayHaveFailed: Bool, errors: inout [Diagnostic],
    ) -> IRExecutable? {
        guard let executable = IRExecutable(program) else {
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
    static func accepted<Value>(_ value: Value?, errors: [Diagnostic]) throws(CompilationError) -> Value {
        let endsCompile = errors.contains { $0.severity == .error }
        guard !endsCompile, let value else { throw .rejected(errors.inSourceOrder) }
        return value
    }

    /// The object code for the host that `executable` compiles to, as a build of the source at `sourcePath`.
    static func objectCode(
        of executable: IRExecutable, build: Build, sourcePath: String,
    ) throws(CompilationError) -> [UInt8] {
        do {
            return try LLVMEmitter.objectCode(for: executable, sourcePath: sourcePath, build: build)
        } catch {
            // LLVM fails only through a fault in rayoc or in LLVM, never one in the program.
            throw .failed("internal error: \(error.message)")
        }
    }

    /// Writes `objectCode` to the file at `path` through `writeFile`, which returns whether it could.
    static func write(
        _ objectCode: [UInt8], to path: String, writeFile: (String, [UInt8]) -> Bool,
    ) throws(CompilationError) {
        // A file that can't be written leaves the compile without its result.
        guard writeFile(path, objectCode) else { throw .failed("can't write '\(path)'") }
    }
}
