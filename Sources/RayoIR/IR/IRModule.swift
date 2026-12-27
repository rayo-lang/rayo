import RayoCheckedModule

/// A module whose functions are expressed as basic blocks over numbered locals.
public struct IRModule: Equatable, Sendable {
    public let name: ModuleName
    /// The memory layout of each type in the module.
    public var types: TypeTable
    public var functions: FunctionTable
    /// The body of each function that has one, and isn't tainted.
    public var bodies: [FunctionID: IRBody]
    /// What a call of each function may do through pointers.
    public let pointers: PointerEffects
    /// What the module is built as, with the function that an executable starts at.
    public let product: Product

    public init(
        name: consuming ModuleName,
        types: consuming TypeTable,
        functions: consuming FunctionTable,
        bodies: consuming [FunctionID: IRBody],
        pointers: consuming PointerEffects,
        product: consuming Product,
    ) {
        self.name = consume name
        self.types = consume types
        self.functions = consume functions
        self.bodies = consume bodies
        self.pointers = consume pointers
        self.product = consume product
    }

    /// The ID and the body of each function that has a body, in the order of their IDs.
    public var definedFunctions: [(id: FunctionID, body: IRBody)] {
        functions.ids.compactMap { id in bodies[id].map { (id, $0) } }
    }

    /// Drops every function but those of `kept`, which must hold each function that the body of another of them calls.
    public mutating func keep(only kept: borrowing Set<FunctionID>) {
        functions.keep(only: kept)
        bodies = bodies.filter { [kept = copy kept] in kept.contains($0.key) }
    }
}
