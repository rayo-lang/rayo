/// The declarations of one module with names resolved and expressions typed.
/// A declaration keeps its ID even when errors prevent later stages from checking its body.
public struct CheckedModule: Sendable {
    public let name: ModuleName
    public var types: TypeTable
    public var functions: FunctionTable
    /// The body of each function that has one, and isn't tainted.
    public var bodies: [FunctionID: CheckedBody]
    /// The executable entry point. Library functions named `main` have no special role.
    public var main: FunctionID?

    public init(
        name: consuming ModuleName,
        types: consuming TypeTable,
        functions: consuming FunctionTable,
        bodies: consuming [FunctionID: CheckedBody],
        main: consuming FunctionID?,
    ) {
        self.name = consume name
        self.types = consume types
        self.functions = consume functions
        self.bodies = consume bodies
        self.main = consume main
    }
}
