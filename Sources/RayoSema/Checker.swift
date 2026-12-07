import RayoCheckedProgram
import RayoDiagnostics
import RayoSyntax

/// Resolves the names and checks the types of a parsed file, beside std's prelude.
public enum Checker {
    /// The module a program's own declarations belong to.
    static let programModule = "main"
    /// The module std's declarations belong to, its prelude's among them.
    static let stdModule = "std"

    /// Checks `file`, compiled for `target`, where it sees the declarations of `prelude`, std's prelude, and returns
    /// its checked program, which holds a body for each function whose body isn't tainted, with the errors checking
    /// found in `file`. It also says whether a function that failed to parse may have been the file's `main`: one that
    /// failed before its name, or named `main`.
    ///
    /// The program's functions come first, then the prelude's. The prelude's bodies see the prelude's names alone, so
    /// nothing of `file` changes what they mean.
    public static func check(
        _ file: SourceFile, seeing prelude: SourceFile, for target: Target,
    ) -> (program: CheckedProgram, diagnostics: [Diagnostic], mainMayHaveFailed: Bool) {
        let program = FileChecker(file, of: programModule, for: target)
        program.declare()
        let std = checkedPrelude(prelude, numberingFunctionsFrom: program.functionCount, for: target)
        program.declarePrelude(std.calledSignatures)
        program.checkCFunctions(beside: std.cFunctions)
        program.checkBodies()

        let functions = program.checkedFunctions + std.checkedFunctions
        let checked = self.program(of: functions, types: program.types, main: program.main)
        return (checked, program.errors.list.inSourceOrder, program.mainMayHaveFailed)
    }

    /// The checked program of `functions`, in the order of their IDs, with `types` and `main`.
    private static func program(
        of functions: [(declaration: FunctionDeclaration?, body: CheckedBody?)], types: TypeTable, main: FunctionID?,
    ) -> CheckedProgram {
        var table = FunctionTable()
        var bodies: [FunctionID: CheckedBody] = [:]
        for (index, function) in functions.enumerated() {
            let id = function.declaration.map { table.declare($0) } ?? table.declareFailed()
            // The table numbers the functions as the checkers did, so each call reaches the function it was checked
            // against.
            precondition(id.index == index, "a checked function keeps its ID")
            bodies[id] = function.body
        }
        return CheckedProgram(types: types, functions: table, bodies: bodies, main: main)
    }

    /// The checker of `prelude`, std's prelude, compiled for `target`, once it has checked every body, numbering its
    /// functions from `firstFunction` on. The prelude is the compiler's own, so it declares no struct, which no program
    /// could number, and reports no error.
    private static func checkedPrelude(
        _ prelude: SourceFile, numberingFunctionsFrom firstFunction: Int, for target: Target,
    ) -> FileChecker {
        let std = FileChecker(prelude, of: stdModule, numberingFunctionsFrom: firstFunction, for: target)
        std.declare()
        std.declarePrelude([])
        std.checkBodies()
        precondition(std.types.structs.isEmpty, "std's prelude declares no struct")
        precondition(std.errors.list.isEmpty, "std's prelude checks with no errors: \(std.errors.list)")
        return std
    }
}
