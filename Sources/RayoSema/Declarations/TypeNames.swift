import RayoCheckedModule

/// The names of a module's types, of every kind, which share one namespace: the type each name declares, and the names
/// whose declarations failed to parse. The types that a struct's fields or an enum's payloads name are looked up here,
/// before any type is laid out.
struct TypeNames {
    /// The type each name declares.
    private var ids: [String: TypeID] = [:]
    /// The names of the types whose declarations failed to parse, which name no type.
    private var unparsed: Set<String> = []

    /// Declares `name` as the name of the type `id`.
    mutating func declare(_ name: consuming String, as id: consuming TypeID) {
        ids[name] = id
    }

    /// Declares `name` as the name of a type whose declaration failed to parse, which names no type.
    mutating func declareUnparsed(_ name: consuming String) {
        unparsed.insert(name)
    }

    /// The ID of the type called `name`, or nil where no type that parsed has the name.
    func id(named name: borrowing String) -> TypeID? {
        ids[copy name]
    }
}

extension TypeNames: TypeLookup {
    func isDeclared(_ name: borrowing String) -> Bool {
        id(named: name) != nil || hasFailed(named: name)
    }

    func type(named name: borrowing String) -> RayoType? {
        id(named: name).map(RayoType.named)
    }

    func hasFailed(named name: borrowing String) -> Bool {
        unparsed.contains(copy name)
    }

    /// Admits every array, since a field's array is checked to fit in memory as the type that holds it is laid out.
    func admits(_ array: borrowing RayoType) -> Bool {
        true
    }
}
