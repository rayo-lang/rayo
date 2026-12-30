import RayoCheckedModule

/// A module's named types, of every kind, once they are laid out: their names, the types that can't be laid out, and
/// the table of the others, with their fields and cases.
struct NamedTypes {
    /// The types of a module that declares none.
    static let none = NamedTypes(names: TypeNames(), unlaidOut: [], table: TypeTable(entries: []))

    private var names: TypeNames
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

    /// Declares the types in the bodies of `extensions` as ones that the bodies can't hold.
    mutating func declareRefused(in extensions: borrowing [Extension]) {
        for added in copy extensions {
            if let type = added.type {
                names.declareRefused(among: added.declaration.members, inBodyOf: type)
            }
        }
    }

    /// Whether a value of `type`, which fits in memory, may lie on the stack.
    func fitsOnStack(_ type: borrowing RayoType) -> Bool {
        table.fitsOnStack(type)
    }

    /// Whether a value of `type`, which fits in memory, takes any, as an empty struct doesn't.
    func takesMemory(_ type: borrowing RayoType) -> Bool {
        table.layout(of: type).size > 0
    }

    /// How code may copy a value of `type`.
    func copyability(of type: borrowing RayoType) -> Copyability {
        table.copyability(of: type)
    }

    /// The first part of a value of `type` that is move-only by its own type's declaration, or nil where `type` is
    /// copyable.
    func moveOnlyPart(of type: borrowing RayoType) -> MoveOnlyPart? {
        table.moveOnlyPart(of: type)
    }

    /// Whether `type` is one whose own declaration has a `deinit`.
    func declaresDeinit(_ type: borrowing RayoType) -> Bool {
        declared(type)?.declaresDeinit ?? false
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
}

extension NamedTypes: TypeLookup {
    func isDeclared(_ name: borrowing String) -> Bool {
        names.isDeclared(name)
    }

    func type(named name: borrowing String) -> RayoType? {
        names.type(named: name)
    }

    /// Whether the declaration of `name` failed, as a second one of it does, or the type called so can't be laid out.
    func hasFailed(named name: borrowing String) -> Bool {
        names.hasFailed(named: name) || names.id(named: name).map { unlaidOut.contains($0) } ?? false
    }

    /// Whether the struct or enum `id` can't be laid out, and so has no values.
    func hasFailed(_ id: borrowing StructID) -> Bool {
        unlaidOut.contains(.structure(copy id))
    }

    func isRefused(_ name: borrowing String, inBodyOf owner: borrowing RayoType) -> Bool {
        names.isRefused(name, inBodyOf: owner)
    }

    /// Admits an array whose size in bytes fits in an Int.
    func admits(_ array: borrowing RayoType) -> Bool {
        table.fitsInMemory(array)
    }
}
