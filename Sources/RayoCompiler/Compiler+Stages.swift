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
        for target: consuming Target = .host, as kind: borrowing ProgramKind = .library,
    ) -> Compilation<CheckedProgram> {
        then { trees, errors in
            let checked = Checker.check(trees.file, seeing: trees.prelude, for: target, as: kind)
            errors += checked.diagnostics
            return checked.program
        }
    }
}

extension Compiler {
    static let preludeFile = SourceFileID(index: 1)

    static func sourcePaths(compiling path: borrowing String) -> SourcePaths {
        SourcePaths([.compiled: copy path, preludeFile: Std.preludePath])
    }

    static func parse(
        _ source: consuming [UInt8], prelude: consuming [UInt8] = Std.prelude,
    ) -> Compilation<ParsedProgram> {
        // Parse the prelude embedded in `rayoc` even if the user's source file fails to parse.
        // This keeps errors in the prelude visible.
        var errors: [Diagnostic] = []
        let file = syntaxTree(of: consume source, in: .compiled, errors: &errors)
        let standard = syntaxTree(of: consume prelude, in: preludeFile, errors: &errors)

        // The checker needs the prelude's declarations to resolve names in the user's program.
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

    static func lowerAndCheckOwnership(
        _ checked: borrowing CheckedProgram, errors: inout [Diagnostic],
    ) -> IRProgram {
        // Make the program's control flow explicit for ownership checking.
        let ir = Lowering.lower(checked)

        // End each access at its last use and collect errors from every function.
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
