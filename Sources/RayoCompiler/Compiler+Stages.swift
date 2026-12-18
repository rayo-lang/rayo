import RayoCheckedProgram
import RayoDiagnostics
import RayoIR
import RayoLLVM
import RayoOwnership
import RayoSema
import RayoSource
import RayoStd
import RayoSyntax

extension Compilation where Value == Compiler.Trees {
    consuming func checkSemantics(for target: consuming Target = .host) -> Compilation<Compiler.Checked> {
        then { trees, errors in
            let checked = Checker.check(trees.file, seeing: trees.prelude, for: target)
            errors += checked.diagnostics
            return ProgramResult(program: checked.program, mainMayHaveFailed: checked.mainMayHaveFailed)
        }
    }

    /// The common path for checking, printing IR and building an object file.
    consuming func frontEnd(for target: consuming Target = .host) -> Compilation<Compiler.Lowered> {
        checkSemantics(for: consume target)
            .then(Compiler.lowerAndCheckOwnership)
    }
}

extension Compiler {
    typealias Trees = (file: SourceFile, prelude: SourceFile)
    typealias Checked = ProgramResult<CheckedProgram>
    typealias Lowered = ProgramResult<IRProgram>

    static let preludeFile = SourceFileID(index: 1)

    static func sourcePaths(compiling path: borrowing String) -> SourcePaths {
        SourcePaths([.compiled: copy path, preludeFile: Std.preludePath])
    }

    /// Parse both files even if one is invalid so diagnostics include both sources.
    static func parse(
        _ path: borrowing String, readFile: borrowing (String) -> [UInt8]?, prelude: consuming [UInt8] = Std.prelude,
    ) throws(CompilationError) -> Compilation<Trees> {
        let source = try source(at: path, readFile: readFile)
        var errors: [Diagnostic] = []
        let file = syntaxTree(of: consume source, in: .compiled, errors: &errors)
        let standard = syntaxTree(of: consume prelude, in: preludeFile, errors: &errors)
        guard let file, let standard else { return Compilation(value: nil, diagnostics: consume errors) }
        return Compilation(value: (consume file, consume standard), diagnostics: consume errors)
    }

    /// The bytes of the source file at `path`, which `readFile` reads. A file it can't read stops the compile.
    private static func source(
        at path: borrowing String, readFile: borrowing (String) -> [UInt8]?,
    ) throws(CompilationError) -> [UInt8] {
        // A file that can't be read leaves nothing to compile.
        guard let source = readFile(path) else { throw .failed("can't read '\(path)'") }
        return source
    }

    /// Syntax errors leave a partial tree for later checks. Invalid UTF-8 leaves no tree.
    private static func syntaxTree(
        of source: consuming [UInt8], in file: borrowing SourceFileID, errors: inout [Diagnostic],
    ) -> SourceFile? {
        let (tree, diagnostics) = Parser.parse(source, in: file)
        errors += diagnostics
        return tree
    }

    /// Ownership checks run even when the caller wants to print the earlier checked program.
    static func lowerAndCheckOwnership(_ checked: borrowing Checked, errors: inout [Diagnostic]) -> Lowered {
        let ir = Lowering.lower(checked.program)
        let (owned, found) = OwnershipChecker.check(ir)
        errors += found.values.joined()
        return Lowered(program: consume owned, mainMayHaveFailed: checked.mainMayHaveFailed)
    }

    /// Only object files need an entry point. A failed declaration may already explain why `main` is missing.
    static func requireMain(_ lowered: consuming Lowered, errors: inout [Diagnostic]) -> IRExecutable? {
        guard let executable = IRExecutable(lowered.program) else {
            if !lowered.mainMayHaveFailed {
                let start = SourceLocation(line: 1, column: 1, offset: 0)
                errors.append(Diagnostic(.noMain, at: SourceRange(start, start)))
            }
            return nil
        }
        return consume executable
    }

    /// Emit object code for the host, using the source and prelude paths for debug information.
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

    /// Write the object file or report which path failed.
    static func write(
        _ objectCode: borrowing [UInt8], to path: borrowing String, writeFile: borrowing (String, [UInt8]) -> Bool,
    ) throws(CompilationError) {
        // A file that can't be written leaves the compile without its result.
        guard writeFile(path, objectCode) else { throw .failed("can't write '\(path)'") }
    }
}
