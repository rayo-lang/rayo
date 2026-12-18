/// The functions a program declares, each named by its `FunctionID`. A function whose declaration failed, or that the
/// program dropped, keeps its ID, with no declaration under it, and no body of the program reaches it.
public struct FunctionTable: Equatable, Sendable {
    /// The declarations, indexed by `FunctionID`, nil for a function whose declaration failed or that was dropped.
    private var declarations: [FunctionDeclaration?] = []

    /// A table that declares no function.
    public init() {}

    /// The ID of each function whose declaration checked, in the order the table declared them.
    public var ids: [FunctionID] {
        declarations.indices.filter { declarations[$0] != nil }.map { FunctionID(index: $0) }
    }

    /// The declaration of the function `id`, which must have checked.
    public subscript(id: FunctionID) -> FunctionDeclaration {
        // A body that reaches a failed declaration is tainted, and no stage after checking sees it; one that reaches a
        // function reaches no dropped one, since only unreached functions are dropped.
        guard let declaration = declarations[id.index] else {
            preconditionFailure("function \(id.index) failed to declare or was dropped, so no checked body reaches it")
        }
        return declaration
    }

    /// Adds `declaration` to the table, and returns its ID, which comes after every function declared before it.
    public mutating func declare(_ declaration: FunctionDeclaration) -> FunctionID {
        declarations.append(declaration)
        return FunctionID(index: declarations.count - 1)
    }

    /// Adds a function whose declaration failed to the table, and returns its ID, which comes after every function
    /// declared before it.
    public mutating func declareFailed() -> FunctionID {
        declarations.append(nil)
        return FunctionID(index: declarations.count - 1)
    }

    /// Removes the declaration of the function `id`, which keeps its ID, so every other function keeps its own.
    mutating func drop(_ id: FunctionID) {
        declarations[id.index] = nil
    }
}
