import RayoCheckedProgram
import RayoDiagnostics
import RayoSyntax

/// Resolves the names and checks the types of a parsed file, beside std's prelude.
public enum Checker {
    /// Checks `file`, compiled for `target`, where it sees the declarations of `prelude`, std's prelude, and returns
    /// its checked program, with the errors checking found in either, each at its place in its own file. It also says
    /// whether a function that failed to parse may have been the file's `main`: one that failed before its name, or
    /// named `main`.
    ///
    /// The checked program holds only the functions that `main` reaches, and the laws where `keepingLaws` says, from
    /// either file, and a body for each of those whose body isn't tainted. Every function is checked, so one that
    /// neither reaches still reports its errors. The program's functions come first, then the prelude's. The prelude's
    /// bodies see the prelude's names alone, so nothing of `file` changes what they mean.
    public static func check(
        _ file: SourceFile, seeing prelude: SourceFile, for target: Target, keepingLaws: Bool = false,
    ) -> (
        program: CheckedProgram, diagnostics: [Diagnostic], mainMayHaveFailed: Bool,
    ) {
        let (program, std) = FileChecker.checkedProgram(file, beside: prelude, for: target)
        // A struct of the prelude would take an ID that one of the program's has, since each module numbers its own.
        precondition(std.types.structs.isEmpty, "std's prelude declares no struct")

        let functions = program.checkedFunctions + std.checkedFunctions
        let whole = self.program(of: functions, types: program.types, main: program.main, laws: program.laws)
        let checked = whole.withoutUnreachedFunctions(keepingLaws: keepingLaws)
        return (checked, (program.errors.list + std.errors.list).inSourceOrder, program.mainMayHaveFailed)
    }

    /// The checked program of `functions`, in the order of their IDs, with `types`, `main` and `laws`.
    private static func program(
        of functions: [(declaration: FunctionDeclaration?, body: CheckedBody?)], types: TypeTable, main: FunctionID?,
        laws: [FunctionID],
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
        return CheckedProgram(types: types, functions: table, bodies: bodies, main: main, laws: laws)
    }
}
