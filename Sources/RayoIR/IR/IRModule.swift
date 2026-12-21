import RayoCheckedModule

/// A module whose functions are expressed as basic blocks over numbered locals.
public struct IRModule: Equatable, Sendable {
    public let name: ModuleName
    /// The memory layout of each type in the module.
    public var types: TypeTable
    public var functions: FunctionTable
    /// The body of each function that has one, and that no stage has found an error in.
    public var bodies: [FunctionID: IRBody]
    /// The function a run of the program starts at, or nil for a library, which has none.
    public var main: FunctionID?

    public init(
        name: consuming ModuleName,
        types: consuming TypeTable,
        functions: consuming FunctionTable,
        bodies: consuming [FunctionID: IRBody],
        main: consuming FunctionID?,
    ) {
        self.name = consume name
        self.types = consume types
        self.functions = consume functions
        self.bodies = consume bodies
        self.main = consume main
    }

    /// The ID and the body of each function that has a body, in the order of their IDs.
    public var definedFunctions: [(id: FunctionID, body: IRBody)] {
        functions.ids.compactMap { id in bodies[id].map { (id, $0) } }
    }
}
