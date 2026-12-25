/// The declarations of one module with names resolved and expressions typed.
/// A declaration keeps its ID even when errors prevent later stages from checking its body.
public struct CheckedModule: Sendable {
    public let name: ModuleName
    public var types: TypeTable
    public var functions: FunctionTable
    /// The body of each function that has one, and isn't tainted.
    public var bodies: [FunctionID: CheckedBody]
    /// What the module is built as, with the function that an executable starts at.
    public let product: Product

    public init(
        name: consuming ModuleName,
        types: consuming TypeTable,
        functions: consuming FunctionTable,
        bodies: consuming [FunctionID: CheckedBody],
        product: consuming Product,
    ) {
        self.name = consume name
        self.types = consume types
        self.functions = consume functions
        self.bodies = consume bodies
        self.product = consume product
    }
}
