import RayoCheckedModule
import RayoSyntax

/// The names of a module's types, of every kind, which share one namespace: the type each name declares, and the names
/// whose declarations failed. Beside them are the names of the types declared in a type's body, which can't hold one.
/// The types that a struct's fields or an enum's payloads name are looked up here, before any type is laid out.
struct TypeNames {
    /// The type each name declares.
    private var ids: [String: TypeID] = [:]
    /// The names whose uses report nothing more: those of the types whose declarations failed to parse, and those that
    /// another declaration has too.
    private var failed: Set<String> = []
    /// The names of the types declared in the bodies of each type and of its extensions, which can't hold one.
    private var refused: [RayoType: Set<String>] = [:]

    /// Declares `name` as the name of the type `id`.
    mutating func declare(_ name: consuming String, as id: consuming TypeID) {
        ids[name] = id
    }

    /// Declares `name` as one whose declaration failed, whether or not a type is called so, so its uses report nothing
    /// more.
    mutating func declareFailed(_ name: consuming String) {
        failed.insert(name)
    }

    /// Declares the name of each type among `members`, which a body of `owner` holds, as one that names no type there,
    /// since the body can't hold one. The name `_` names nothing.
    mutating func declareRefused(among members: borrowing [Declaration], inBodyOf owner: borrowing RayoType) {
        for member in copy members where member.declaresType {
            if let name = member.name, name != "_" {
                refused[copy owner, default: []].insert(name)
            }
        }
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
        failed.contains(copy name)
    }

    /// None has, since a type that failed to parse gets no ID, and none is laid out yet.
    func hasFailed(_ id: borrowing StructID) -> Bool {
        false
    }

    func isRefused(_ name: borrowing String, inBodyOf owner: borrowing RayoType) -> Bool {
        refused[copy owner]?.contains(copy name) ?? false
    }

    /// Admits every array, since a field's array is checked to fit in memory as the type that holds it is laid out.
    func admits(_ array: borrowing RayoType) -> Bool {
        true
    }
}
