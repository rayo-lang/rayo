/// The `deinit`s that destroying values runs, which no expression shows as a call: that of each value's own type, and
/// those of the types it holds by value at any depth.
struct ReachedDeinits: ~Copyable {
    /// Whether there is any `deinit` to find.
    let canFindAny: Bool

    /// The `deinit`s found that no one took yet.
    private var found: [FunctionID] = []

    private let types: TypeTable
    private let functions: FunctionTable
    /// The structs and enums looked into already.
    private var seen: Set<StructID> = []

    /// Finds the `deinit`s that `functions` declares for the structs and enums of `types`.
    init(among functions: consuming FunctionTable, of types: consuming TypeTable) {
        canFindAny = types.declareDeinits
        self.types = types
        self.functions = functions
    }

    /// Gives the `deinit`s found since it was last asked. It gives each only once.
    mutating func takeFound() -> [FunctionID] {
        defer {
            found = []
        }
        return found
    }

    /// Adds the `deinit`s that destroying a value of `type` runs.
    mutating func add(destroying type: borrowing RayoType) {
        // Most types have nothing to destroy, and keep that answer.
        guard types.needsDestroying(type) else {
            return
        }

        // Look into each struct and enum once.
        switch copy type {
        case .array(_, let element):
            add(destroying: element)
        case .named(.structure(let id)):
            guard seen.insert(id).inserted else {
                return
            }
            if let deinitializer = functions.deinitializer(of: id) {
                found.append(deinitializer)
            }
            for held in types[id].heldTypes {
                add(destroying: held)
            }
        case .scalar,
            .pointer,
            .void:
            break
        }
    }
}
