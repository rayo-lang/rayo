import RayoCheckedModule
import RayoSource
import RayoSyntax

/// Declares the names of a module's types, of every kind, before anything resolves a type, so that a type may name any
/// type of the module. Types of every kind share one namespace.
struct TypeNameChecker {
    let errors: ErrorList
    /// The module's top-level names, which say whether a name belongs to a type or to functions.
    let names: TopLevelNames
    /// The module that declares the types.
    let module: ModuleName
    /// The index of the module's first type. The program numbers its modules' types in one sequence.
    let firstIndex: Int

    /// Declares the name of each type among `topLevel`, in source order, and returns the names, with the ID of the type
    /// that each declaration the target keeps declares, nil for one that declares no type or gets no ID.
    ///
    /// A type whose name is `_` or another type's is reported, and gets no ID. A type whose name belongs to the
    /// module's functions is reported, and still declared. A type whose declaration failed to parse after its name
    /// takes the name, and gets no ID. The uses of a name that failed to parse, or that another declaration has too,
    /// report nothing more.
    func declare(
        _ topLevel: borrowing TopLevelDeclarations,
    ) -> (types: TypeNames, ids: [TypeID?]) {
        // Give each declaration its ID, or none, in source order.
        var types = TypeNames()
        var ids: [TypeID?] = []
        var numbering = TypeID.Numbering(module: module, nextIndex: firstIndex)
        for declaration in topLevel.kept {
            // A function and a type that failed before its name get no ID.
            guard declaration.declaresType, let identifier = declaration.identifier else {
                ids.append(nil)
                continue
            }

            // A type that can't take its name gets no ID either.
            let name = identifier.text
            guard takesName(name, at: identifier.location, besides: types) else {
                ids.append(nil)
                continue
            }

            // Only a type that takes its name is numbered, so each lies at its ID's index; one that failed to parse
            // takes the name with no ID.
            let id = numbering.id(for: declaration)
            if let id {
                types.declare(name, as: id)
                refuseTypes(inBodyOf: declaration, as: id, in: &types)
            } else {
                types.declareFailed(name)
            }
            ids.append(id)
        }

        // A use of a name that another declaration has too might mean that one.
        for name in names.contested {
            types.declareFailed(name)
        }

        // A type of a `static if` that failed is one whose uses report nothing more, unless a type the target keeps
        // has the name.
        for declaration in topLevel.unresolved where declaration.declaresType {
            guard let name = declaration.name, !types.isDeclared(name) else {
                continue
            }
            types.declareFailed(name)
        }
        return (types, ids)
    }

    /// Declares the name of each type in the body of `declaration`, which declares the type `id`, as one the body can't
    /// hold. It is reported with the body's other members, once the types are laid out.
    private func refuseTypes(
        inBodyOf declaration: borrowing Declaration,
        as id: borrowing TypeID,
        in types: inout TypeNames,
    ) {
        for member in declaration.members where member.declaresType {
            if let name = member.name {
                types.declareRefused(name, inBodyOf: copy id)
            }
        }
    }

    /// Whether a type may take `name`, which is written at `range`. Reports a name that is `_` or another type's,
    /// which the type can't take, and one that belongs to the module's functions, which it still takes.
    private func takesName(
        _ name: borrowing String,
        at range: borrowing SourceLocation,
        besides types: borrowing TypeNames,
    ) -> Bool {
        // `_` names nothing.
        let name = copy name
        guard errors.isNaming(name, at: range) else {
            return false
        }

        // A type before it holds the name already, whatever its kind.
        guard !types.isDeclared(name) else {
            errors.report(.alreadyDeclared(name: name), at: copy range)
            return false
        }

        // The type takes the name even when it belongs to functions, so that its body is still checked.
        if names.kind(of: name) == .functions {
            errors.report(.alreadyDeclared(name: name), at: copy range)
        }
        return true
    }
}

private extension TypeID {
    /// Gives the types that `module` declares their IDs in source order, from `nextIndex` on, so that each type lies at
    /// its ID's index in the program's table.
    struct Numbering {
        let module: ModuleName
        /// The index that the next struct or enum takes.
        var nextIndex: Int

        /// The ID of the type that `declaration` declares, or nil where it declares no type, or failed to parse.
        mutating func id(for declaration: borrowing Declaration) -> TypeID? {
            switch declaration.kind {
            // Structs and enums are numbered together.
            case .structure(let structure):
                return nextID(named: structure.name)
            case .enumeration(let type):
                return nextID(named: type.name)

            // No other declaration makes a type.
            case .function,
                .initializer,
                .deinitializer,
                .extension,
                .failed:
                return nil
            }
        }

        /// The ID of the next struct or enum, which is called `name`.
        private mutating func nextID(named name: borrowing String) -> TypeID {
            defer {
                nextIndex += 1
            }
            return .structure(StructID(module: module, index: nextIndex, name: copy name))
        }
    }
}
