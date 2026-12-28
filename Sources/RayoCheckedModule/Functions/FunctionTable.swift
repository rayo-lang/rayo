/// The functions a program declares, each named by its `FunctionID`. A function whose declaration failed, or that the
/// program dropped, keeps its ID, with no declaration under it, and no body of the program reaches it.
public struct FunctionTable: Equatable, Sendable {
    /// The declarations, indexed by `FunctionID`, nil for a function whose declaration failed or that was dropped.
    private var declarations: [FunctionDeclaration?] = []
    /// The `deinit` of each type that declares one.
    private var deinitializers: [StructID: FunctionID] = [:]

    /// A table that declares no function.
    public init() {}

    /// The ID of each function whose declaration checked, in the order the table declared them.
    public var ids: [FunctionID] {
        declarations.indices.filter { declarations[$0] != nil }.map { FunctionID(index: $0) }
    }

    /// The same IDs, those of the functions that `module` declares before those of its dependencies, as a program's
    /// text lists them.
    public func ids(listingFirst module: ModuleName) -> [FunctionID] {
        let own = ids.filter { self[$0].module == module }
        return own + ids.filter { self[$0].module != module }
    }

    /// The index of the next function added to the table, which counts those that failed to declare or were dropped.
    var nextIndex: Int {
        declarations.count
    }

    /// The `deinit` that the type `type` declares, or nil where it declares none, or the program dropped it.
    public func deinitializer(of type: borrowing StructID) -> FunctionID? {
        let id = deinitializers[copy type]
        return id.flatMap { declarations[$0.index] == nil ? nil : $0 }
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
        // A type's `deinit` is found by its type, since no code names it.
        let id = FunctionID(index: declarations.count)
        declarations.append(declaration)
        if case .deinitializer(let type) = declaration.owner {
            deinitializers[type] = id
        }
        return id
    }

    /// Adds a function whose declaration failed to the table, and returns its ID, which comes after every function
    /// declared before it.
    public mutating func declareFailed() -> FunctionID {
        declarations.append(nil)
        return FunctionID(index: declarations.count - 1)
    }

    /// Drops the declaration of every function but those of `kept`, which must hold each function that the body of
    /// another of them calls. Every function keeps its ID, so the calls in those bodies stay valid.
    public mutating func keep(only kept: borrowing Set<FunctionID>) {
        for id in ids where !kept.contains(id) {
            declarations[id.index] = nil
        }
    }
}
