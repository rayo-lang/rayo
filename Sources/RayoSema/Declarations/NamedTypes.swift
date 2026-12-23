import RayoCheckedModule

/// The module's named types, of every kind, which share one namespace: the type each name declares, the types whose
/// declarations failed, and, once the types are checked, the table of those that can be laid out, with their fields.
struct NamedTypes {
    /// The type each name declares.
    private var ids: [String: TypeID] = [:]
    /// The names of the types whose declarations failed to parse, which name no type.
    private var unparsed: Set<String> = []
    /// The types that can't be laid out, whose uses report nothing more.
    private var unlaidOut: Set<TypeID> = []
    /// The types that can be laid out, which lay out every type that holds them; nil until the types are checked,
    /// while their fields' types are resolved.
    private var table: TypeTable?

    /// Declares `name` as the name of the type `id`.
    mutating func declare(_ name: consuming String, as id: consuming TypeID) {
        ids[name] = id
    }

    /// Declares `name` as the name of a type whose declaration failed to parse, which names no type.
    mutating func declareUnparsed(_ name: consuming String) {
        unparsed.insert(name)
    }

    /// Declares the type `id` as one that can't be laid out, whose uses report nothing more.
    mutating func declareUnlaidOut(_ id: consuming TypeID) {
        unlaidOut.insert(id)
    }

    /// Declares `table`, the types that can be laid out, so that each type resolved from here on is checked to fit in
    /// memory.
    mutating func declare(_ table: consuming TypeTable) {
        self.table = table
    }

    /// Whether a type of the module is called `name`, whether or not its declaration parsed.
    func isDeclared(_ name: borrowing String) -> Bool {
        let name = copy name
        return ids[name] != nil || unparsed.contains(name)
    }

    /// The type called `name`, or nil where no type has the name, or the declaration of the type that has it failed
    /// to parse.
    func type(named name: borrowing String) -> RayoType? {
        ids[copy name].map(RayoType.named)
    }

    /// Whether the type called `name` failed to parse, or can't be laid out.
    func hasFailed(named name: borrowing String) -> Bool {
        if let id = ids[copy name] {
            unlaidOut.contains(id)
        } else {
            unparsed.contains(name)
        }
    }

    /// Whether the size of a value of `type`, which isn't Void, fits in an Int. Every type fits until the types are
    /// checked, which reports those that don't.
    func fitsInMemory(_ type: borrowing RayoType) -> Bool {
        table?.fitsInMemory(type) ?? true
    }

    /// Whether a value of `type`, which fits in memory, may lie on the stack. Only a body or a function's signature
    /// asks, once the types are laid out.
    func fitsOnStack(_ type: borrowing RayoType) -> Bool {
        // Laying the types out comes before every body and signature.
        guard let table else {
            preconditionFailure("the types aren't laid out yet, so no value lies on the stack")
        }
        return table.fitsOnStack(type)
    }

    /// Whether a value of `type`, which fits in memory, takes any, as an empty struct doesn't. Only a body asks, once
    /// the types are laid out.
    func takesMemory(_ type: borrowing RayoType) -> Bool {
        // Laying the types out comes before every body.
        guard let table else {
            preconditionFailure("the types aren't laid out yet, so no body is checked")
        }
        return table.layout(of: type).size > 0
    }

    /// Whether `type` is implicitly copyable, so that a position copies a value of it from a place with no `copy`
    /// written. Only a body asks, once the types are laid out.
    func isImplicitlyCopyable(_ type: borrowing RayoType) -> Bool {
        // Laying the types out comes before every body.
        guard let table else {
            preconditionFailure("the types aren't laid out yet, so no body is checked")
        }
        return table.isImplicitlyCopyable(type)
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
        guard case .named(.structure(let id)) = copy type, !hasFailed(named: id.name) else {
            return nil
        }
        return table?[id]
    }

    /// What `callee`, whose parameters are of `parameters` and whose result is a value of `result`, may do through
    /// pointers. Only a body asks, once the types are laid out.
    func pointers(
        of callee: borrowing Callee,
        taking parameters: borrowing [RayoType],
        returning result: borrowing RayoType,
    ) -> CallPointers {
        // Laying the types out comes before every body.
        guard let table else {
            preconditionFailure("the types aren't laid out yet, so no body is checked")
        }
        return callee.pointers(taking: parameters, returning: result, among: table)
    }
}
