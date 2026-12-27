import RayoCheckedModule
import RayoDiagnostics
import RayoSource
import RayoSyntax

/// What a module declares: its laid-out types, its functions' signatures, its C functions and its `main`. It doesn't
/// change once it is made, so every body checked against it sees the same declarations.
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
    private(set) var declarations: Declarations

    /// The module's source, whose tokens an error may quote.
    private let source: ParsedModule
    /// The declarations that the target keeps, and those of each `static if` that failed.
    private let topLevel: TopLevelDeclarations
    /// The ID of the module's first function. The program numbers its modules' functions in one sequence, so a later
    /// module's start after an earlier one's.
    private let firstFunction: Int
    /// The functions the module declares, in the order of their IDs, from `firstFunction` on.
    private let functions: [DeclaredFunction]
    /// The C functions that fail, since another C function declares their C symbol, or their name is `_`, which is no
    /// symbol. So the checked program declares each symbol once.
    private var rejectedCFunctions: Set<FunctionID>

    /// Declares every function of the module whose types are `types`, numbering them from `firstFunction` on. A
    /// library has no `main`.
    init(
        declaring types: borrowing DeclaredTypes,
        numberingFunctionsFrom firstFunction: consuming Int = 0,
        as kind: borrowing ProductKind? = nil,
    ) {
        // Declare the functions, reporting each that can't be.
        let checker = DeclarationChecker(declaring: types, numberingFunctionsFrom: copy firstFunction, as: kind)
        declarations = checker.declarations
        functions = checker.functions
        calledByName = checker.calledByName
        main = checker.main
        cFunctions = checker.cFunctions
        rejectedCFunctions = checker.rejectedCFunctions

        // Keep what checking the bodies reads.
        source = types.module
        target = types.target
        topLevel = types.topLevel
        self.firstFunction = firstFunction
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

    /// Whether the declaration of the function `id` failed: its signature did, or it is a C function that takes no C
    /// symbol of its own.
    func hasFailed(_ id: borrowing FunctionID) -> Bool {
        let id = copy id
        return self[id].signature.hasFailed || rejectedCFunctions.contains(id)
    }

    /// The module as its bodies see it beside `prelude`: with the prelude's functions, where the module's own types
    /// and functions leave them free, and the members of its types.
    ///
    /// Reports each C function that the prelude declares with other types. Both are one C symbol, which takes one set
    /// of types, so the module's fails, and the calls of its name report nothing more.
    func seeing(_ prelude: borrowing ExportedDeclarations, reporting errors: borrowing ErrorList) -> DeclaredModule {
        // Add what the prelude declares.
        var module = self
        module.declarations.declarePrelude(prelude)

        // A C symbol takes one set of types.
        for (name, own) in cFunctions {
            // Skip a function that the prelude doesn't declare, or declares with the same types.
            guard let other = prelude.cFunctions[name], !own.signature.agreesOnCTypes(with: other.signature) else {
                continue
            }

            // Report it, and fail the module's declaration.
            let code = ErrorCode.cSymbolDeclaredByPrelude(name: name, declaration: other.spelling)
            errors.report(code, at: own.declaration.identifier.location)
            module.rejectedCFunctions.insert(own.id)
            module.declarations.declareFailedFunction(named: name)
        }
        return module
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
