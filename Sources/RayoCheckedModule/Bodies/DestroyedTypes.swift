/// The structs and enums that a body destroys values of, which no expression shows as a call: those whose values its
/// locals own, and those whose values its expressions make or take out of a place. A type that holds another by value
/// stands for it too.
struct DestroyedTypes: ~Copyable {
    /// The types found that no one took yet, one for each local and expression.
    private var found: [StructID] = []
    /// The program's types, or nil where none of them runs any code as a value is destroyed.
    private let types: TypeTable?

    /// Finds the types among `types`.
    init(among types: consuming TypeTable) {
        self.types = types.declareDeinits ? types : nil
    }

    /// Adds what the end of each of `locals` destroys. A local that refers to a place owns nothing.
    mutating func add(ownedBy locals: borrowing [CheckedLocal]) {
        for local in copy locals where local.kind.ownsValue {
            add(local.type)
        }
    }

    /// Adds what the statement around `expression` destroys where nothing takes the value. One that its place keeps
    /// is destroyed there.
    mutating func add(madeBy expression: borrowing CheckedExpr) {
        let isKept = if case .place(_, let use) = expression.kind {
            use != .move && use != .handOn
        } else {
            expression.lendsPlace
        }
        if !isKept {
            add(expression.type)
        }
    }

    /// Gives the types found since it was last asked.
    mutating func takeFound() -> [StructID] {
        defer {
            found = []
        }
        return found
    }

    private mutating func add(_ type: borrowing RayoType) {
        if let destroyed = types?.destroyedType(in: type) {
            found.append(destroyed)
        }
    }
}
