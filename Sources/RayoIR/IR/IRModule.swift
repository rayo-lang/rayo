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
        name: ModuleName, types: TypeTable, functions: FunctionTable, bodies: [FunctionID: IRBody], main: FunctionID?,
    ) {
        self.name = name
        self.types = types
        self.functions = functions
        self.bodies = bodies
        self.main = main
    }

    /// The ID and the body of each function that has a body, in the order of their IDs.
    public var definedFunctions: [(id: FunctionID, body: IRBody)] {
        functions.ids.compactMap { id in bodies[id].map { (id, $0) } }
    }
}
