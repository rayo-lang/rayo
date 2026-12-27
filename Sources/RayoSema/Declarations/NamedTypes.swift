import RayoCheckedModule

/// A module's named types, of every kind, once they are laid out: their names, the types that can't be laid out, and
/// the table of the others, with their fields and cases.
struct NamedTypes {
    /// The types of a module that declares none.
    static let none = NamedTypes(names: TypeNames(), unlaidOut: [], table: TypeTable(entries: []))

    private let names: TypeNames
    /// The types that can't be laid out, whose uses report nothing more.
    private let unlaidOut: Set<TypeID>
    /// The types that can be laid out, which lay out every type that holds them, after the prelude's types.
    let table: TypeTable

    /// The types called by `names`, laid out in `table`, which leaves out those of `unlaidOut`.
    init(names: consuming TypeNames, unlaidOut: consuming Set<TypeID>, table: consuming TypeTable) {
        self.names = names
        self.unlaidOut = unlaidOut
        self.table = table
    }

    /// Whether a value of `type`, which fits in memory, may lie on the stack.
    func fitsOnStack(_ type: borrowing RayoType) -> Bool {
        table.fitsOnStack(type)
    }

    /// Whether a value of `type`, which fits in memory, takes any, as an empty struct doesn't.
    func takesMemory(_ type: borrowing RayoType) -> Bool {
        table.layout(of: type).size > 0
    }

    /// Whether `type` is implicitly copyable, so that a position copies a value of it from a place with no `copy`
    /// written.
    func isImplicitlyCopyable(_ type: borrowing RayoType) -> Bool {
        table.isImplicitlyCopyable(type)
    }

    /// The struct that `type` is, or nil where it is any other type, or can't be laid out.
    func structure(_ type: borrowing RayoType) -> StructType? {
        if case .structure(let structure)? = declared(type) {
            structure
        } else {
            nil
        }
    }

    /// The enum that `type` is, or nil where it is any other type, or can't be laid out.
    func enumeration(_ type: borrowing RayoType) -> EnumType? {
        if case .enumeration(let enumeration)? = declared(type) {
            enumeration
        } else {
            nil
        }
    }

    /// The struct or the enum that `type` is, or nil where it is neither, or can't be laid out.
    private func declared(_ type: borrowing RayoType) -> NamedType? {
        // A type that can't be laid out has no entry in the table.
        guard case .named(.structure(let id)) = copy type, !unlaidOut.contains(.structure(id)) else {
            return nil
        }
        return table[id]
    }

    /// What `callee`, whose parameters are of `parameters` and whose result is a value of `result`, may do through
    /// pointers.
    func pointers(
        of callee: borrowing Callee,
        taking parameters: borrowing [RayoType],
        returning result: borrowing RayoType,
    ) -> CallPointers {
        callee.pointers(taking: parameters, returning: result, among: table)
    }
}

extension NamedTypes: TypeLookup {
    func isDeclared(_ name: borrowing String) -> Bool {
        names.isDeclared(name)
    }

    func type(named name: borrowing String) -> RayoType? {
        names.type(named: name)
    }

    /// Whether the type called `name` failed to parse, or can't be laid out.
    func hasFailed(named name: borrowing String) -> Bool {
        if let id = names.id(named: name) {
            unlaidOut.contains(id)
        } else {
            names.hasFailed(named: name)
        }
    }

    func isRefused(_ name: borrowing String, inBodyOf owner: borrowing TypeID) -> Bool {
        names.isRefused(name, inBodyOf: owner)
    }

    /// Admits an array whose size in bytes fits in an Int.
    func admits(_ array: borrowing RayoType) -> Bool {
        table.fitsInMemory(array)
    }
}
