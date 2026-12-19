import RayoCheckedProgram
import RayoDiagnostics
import RayoIR
import RayoLLVM
import RayoOwnership
import RayoSema
import RayoSource
import RayoStd
import RayoSyntax

extension Compilation where Value == ParsedProgram {
    consuming func check(
        for target: consuming Target = .host, requiringMain: consuming Bool = false,
    ) -> Compilation<CheckedProgram> {
        then { trees, errors in
            let checked = Checker.check(trees.file, seeing: trees.prelude, for: target)
            errors += checked.diagnostics
            // A failed declaration may already explain the missing entry point.
            if requiringMain && checked.program.main == nil && !checked.mainMayHaveFailed {
                let start = SourceLocation(line: 1, column: 1, offset: 0)
                errors.append(Diagnostic(.noMain, at: SourceRange(start, start)))
            }
            return checked.program
        }
    }
}

extension Compiler {
    static let preludeFile = SourceFileID(index: 1)

    static func sourcePaths(compiling path: borrowing String) -> SourcePaths {
        SourcePaths([.compiled: copy path, preludeFile: Std.preludePath])
    }

    /// Parse both files even if one is invalid so diagnostics include both sources.
    static func parse(
        _ source: consuming [UInt8], prelude: consuming [UInt8] = Std.prelude,
    ) -> Compilation<ParsedProgram> {
        var errors: [Diagnostic] = []
        let file = syntaxTree(of: consume source, in: .compiled, errors: &errors)
        let standard = syntaxTree(of: consume prelude, in: preludeFile, errors: &errors)
        guard let file, let standard else { return Compilation(value: nil, diagnostics: consume errors) }
        let parsed = ParsedProgram(file: consume file, prelude: consume standard)
        return Compilation(value: consume parsed, diagnostics: consume errors)
    }

    /// Syntax errors leave a partial tree for later checks. Invalid UTF-8 leaves no tree.
    private static func syntaxTree(
        of source: consuming [UInt8], in file: borrowing SourceFileID, errors: inout [Diagnostic],
    ) -> SourceFile? {
        let (tree, diagnostics) = Parser.parse(source, in: file)
        errors += diagnostics
        return tree
    }

    /// Lower the checked program to IR and end each access at its last use.
    static func lowerAndCheckOwnership(
        _ checked: borrowing CheckedProgram, errors: inout [Diagnostic],
    ) -> IRProgram {
        let ir = Lowering.lower(checked)
        let (owned, found) = OwnershipChecker.check(ir)
        errors += found.values.joined()
        return consume owned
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
            throw .emissionFailed(error.message)
        }
    }
}
