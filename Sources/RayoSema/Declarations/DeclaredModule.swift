import RayoCheckedModule
import RayoDiagnostics
import RayoSource
import RayoSyntax

/// What a module declares and sees: its laid-out types, its functions' signatures, its C functions and its `main`,
/// beside what the prelude gives it. It doesn't change once it is made, so every body checked against it sees the
/// same declarations.
struct DeclaredModule {
    /// The machine the module is compiled for, which decides the branch each `static if` takes.
    let target: Target
    /// The module's first `main`.
    let main: FunctionID?
    /// The C functions the module declares, by name, each of which is a C symbol.
    let cFunctions: [String: CFunction]
    /// The functions a call reaches by their names, in the order the module declares them.
    let calledByName: [FunctionID]
    /// What the module's names stand for, and the prelude's that it sees.
    let declarations: Declarations

    /// The module's source, whose tokens an error may quote.
    private let source: ParsedModule
    /// The declarations that the target keeps, and those of each `static if` that failed.
    private let topLevel: TopLevelDeclarations
    /// The ID of the module's first function. The program numbers its modules' functions in one sequence, so a later
    /// module's start after an earlier one's.
    private let firstFunction: Int
    /// The functions the module declares, in the order of their IDs, from `firstFunction` on.
    private let functions: [DeclaredFunction]

    /// Declares every function of the module whose types are `types`, which sees `prelude`, and numbers them after the
    /// prelude's. A library has no `main`.
    init(
        declaring types: borrowing DeclaredTypes,
        beside prelude: borrowing ExportedDeclarations = .none,
        as kind: borrowing ProductKind? = nil,
    ) {
        // Declare the functions, reporting each that can't be.
        let checker = DeclarationChecker(declaring: types, beside: prelude, as: kind)
        declarations = checker.declarations
        functions = checker.functions
        calledByName = checker.calledByName
        main = checker.main
        cFunctions = checker.cFunctions

        // Keep what checking the bodies reads.
        source = types.module
        target = types.target
        topLevel = types.topLevel
        firstFunction = prelude.nextFunctionIndex
    }

    /// The module's name.
    var name: ModuleName {
        borrow { source.name }
    }

    /// The IDs of the functions the module declares, in order.
    var functionIDs: [FunctionID] {
        functions.indices.map { FunctionID(index: firstFunction + $0) }
    }

    /// The index of the ID that follows the module's last function.
    var nextFunctionIndex: Int { firstFunction + functions.count }

    /// The function `id`, which the module declares.
    subscript(id: FunctionID) -> DeclaredFunction {
        functions[id.index - firstFunction]
    }

    /// The place that the function `id` destroys, as its body writes it, where that is all the body does and the
    /// function writes no result type, or nil for any other function, one that another module declares included.
    func placeDestroyed(by id: borrowing FunctionID) -> String? {
        guard functions.indices.contains(id.index - firstFunction),
              case .function(let declaration) = self[copy id].kind,
              declaration.result == nil,
              case .body(let block) = declaration.implementation else {
            return nil
        }
        return block.destroyedPlace.map { diagnosticText(at: $0.location) }
    }

    /// Whether the declaration of the function `id` failed.
    func hasFailed(_ id: borrowing FunctionID) -> Bool {
        declarations.hasFailed(id, declaredAs: self[copy id].signature)
    }

    /// Reports a missing `main`, unless an earlier error could have hidden its declaration.
    func requireMain(reporting errors: borrowing ErrorList) {
        guard main == nil, !topLevel.mayHideMain else {
            return
        }
        let start = SourceCoordinate(line: 1, column: 1, offset: 0)
        errors.report(.noMain, at: SourceLocation(start, start))
    }

    /// Formats the selected code for inclusion in a diagnostic message.
    func diagnosticText(at location: borrowing SourceLocation) -> String {
        let file = source.tokenizedFile(withID: location.file)
        return DiagnosticSourceFormatter(file: file).format(location)
    }
}
