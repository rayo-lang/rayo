import RayoCheckedProgram
import RayoDiagnostics
import RayoSyntax

/// Resolves the names and checks the types of a parsed file, beside std's prelude.
public enum Checker {
    /// Checks every declaration in the source file and the prelude. An executable must declare its own `main`.
    /// Diagnostics from both files retain their original locations.
    ///
    /// The checked program holds only the functions `main` reaches, from either file, and a body for each of those
    /// whose body isn't tainted. Every function is checked, so one that `main` doesn't reach still reports its errors.
    /// The program's functions come first, then the prelude's. The prelude's bodies see the prelude's names alone, so
    /// nothing of `file` changes what they mean.
    public static func check(
        _ file: SourceFile, seeing prelude: SourceFile, for target: Target, as kind: borrowing ProgramKind = .library,
    ) -> (program: CheckedProgram, diagnostics: [Diagnostic]) {
        let (program, std) = FileChecker.checkedProgram(file, beside: prelude, for: target)
        switch kind {
        case .library: break
        case .executable: program.requireMain()
        }

        // A struct of the prelude would take an ID that one of the program's has, since each module numbers its own.
        precondition(std.types.structs.isEmpty, "std's prelude declares no struct")

        let functions = program.checkedFunctions + std.checkedFunctions
        let checked = self.program(of: functions, types: program.types, main: program.main).withoutUnreachedFunctions()
        return (checked, (program.errors.list + std.errors.list).inSourceOrder)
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
}
