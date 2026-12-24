import RayoCheckedModule

extension Declarations {
    /// What `name` finds among the members of a value of `type`, or nil where such a value has none of the name. Where
    /// a field shares the name with a function, a call finds the functions, and any other use the field.
    func instanceMember(
        named name: borrowing String,
        of type: consuming RayoType,
        for use: borrowing NameUse,
    ) -> InstanceMember? {
        switch type {
        case .named(.structure(let id)):
            declaredMember(named: name, of: id, for: use)
        case .array(let count, _):
            copy name == "count" ? .count(count) : nil
        case .pointer(let pointee):
            pointerMember(named: name, pointingTo: pointee)
        case .scalar, .void:
            nil
        }
    }

    /// What `name` finds among the members of `type` itself, or nil where it has none of the name. A type's
    /// initializers are its members called `init`.
    func typeMember(named name: borrowing String, of type: consuming RayoType) -> TypeMember? {
        // Find the cases and the static functions of a type that the module declares.
        guard copy name == TypeMember.initializerName else {
            guard case .named(.structure(let id)) = type else {
                return nil
            }
            return members[id]?.statics(named: name)
        }

        // Find the initializers by the kind of the type. An enum has none, and no call makes a pointer.
        switch type {
        case .named(.structure(let id)):
            return types.structure(type).map { .initializers(.primary(id, fields: $0.fields)) }
        case .array(let count, let element):
            return .initializers(.overloads([Signature(fillingArrayOf: count, element)]))
        case .pointer:
            return nil
        case .scalar, .void:
            let initializers = Builtin.initializers(of: type).map(Signature.init(of:))
            return initializers.isEmpty ? nil : .initializers(.overloads(initializers))
        }
    }

    /// The member called `name` of a value of the struct or enum `id`, as `use` finds it.
    private func declaredMember(
        named name: borrowing String,
        of id: borrowing StructID,
        for use: borrowing NameUse,
    ) -> InstanceMember? {
        // Look among the kind that the use prefers first.
        let methods = members[copy id]?.methods(named: name)
        if copy use == .call, let methods {
            return methods
        }

        // Look among the other kind.
        if let field = field(named: name, of: id) {
            return field
        }
        return methods
    }

    /// The field called `name` of the struct `id`. An enum has none.
    private func field(named name: borrowing String, of id: borrowing StructID) -> InstanceMember? {
        // An enum holds the payloads of its cases, which only a match reaches.
        guard let fields = types.structure(.named(.structure(copy id)))?.fields else {
            return nil
        }

        // Find the field by the name it declares.
        for index in fields.indices where fields[index].name == copy name {
            return .field(index: index, fields[index])
        }
        return nil
    }

    /// The member called `name` of a pointer to a value of `pointee`: its `pointee` or one of its methods, which a
    /// pointer to Void lacks, since no value of Void lies at an address.
    private func pointerMember(
        named name: borrowing String,
        pointingTo pointee: consuming RayoType,
    ) -> InstanceMember? {
        // Give a pointer to Void no members.
        guard pointee != .void else {
            return nil
        }

        // Find the property first, and then the methods.
        if copy name == "pointee" {
            return .pointee(pointee)
        }
        guard let method = PointerMethod(named: copy name) else {
            return nil
        }
        return .pointerMethod(method, pointee: pointee)
    }
}
