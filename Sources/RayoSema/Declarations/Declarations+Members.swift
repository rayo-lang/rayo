import RayoCheckedModule

extension Declarations {
    /// What `name` finds among the members of a value of `type`, or nil where such a value has none of the name. Where
    /// a field shares the name with a function, a call finds the functions, and any other use the field.
    func instanceMember(
        named name: borrowing String,
        of type: consuming RayoType,
        for use: borrowing NameUse,
    ) -> InstanceMember? {
        // Find the member that the type has.
        let found: InstanceMember? = switch type {
        case .named(.structure(let id)):
            declaredMember(named: name, of: id, for: use)
        case .scalar:
            methods(named: name, of: type)
        case .array(let count, _):
            copy name == "count" ? .count(count) : nil
        case .pointer(let pointee):
            pointerMember(named: name, pointingTo: pointee)
        case .void:
            nil
        }

        // Where it has none, an extension of no known type may have meant to add it.
        return found ?? (mayHaveFailedInAnyType(name) ? .failed : nil)
    }

    /// The methods called `name` that `type` is declared with, or a declaration of the name that failed, which may be
    /// one in an extension of no known type.
    private func methods(named name: borrowing String, of type: borrowing RayoType) -> InstanceMember? {
        mayHaveFailedInAnyType(name) ? .failed : members[copy type]?.methods(named: name)
    }

    /// What `name` finds among the members of `type` itself, or nil where it has none of the name. A type's
    /// initializers are its members called `init`. One of the name in an extension of no known type may be the type's.
    func typeMember(named name: borrowing String, of type: borrowing RayoType) -> TypeMember? {
        if mayHaveFailedInAnyType(name) {
            .failed
        } else if copy name == TypeMember.initializerName {
            members[copy type, default: DeclaredMembers()].initializers(beside: givenInitializers(of: type))
        } else {
            members[copy type]?.statics(named: name)
        }
    }

    /// The initializers that the compiler gives `type`: a struct's primary one, a number type's conversions and an
    /// array's `init(repeating:)`. No call makes a pointer.
    func givenInitializers(of type: borrowing RayoType) -> [Signature] {
        switch copy type {
        case .named:
            [primaryInitializer(of: type)].compactMap(\.self)
        case .scalar:
            Builtin.initializers(of: type).map(Signature.init(of:))
        case .array(let count, let element):
            [Signature(fillingArrayOf: count, element)]
        case .pointer,
            .void:
            []
        }
    }

    /// The member called `name` of a value of the struct or enum `id`, as `use` finds it.
    private func declaredMember(
        named name: borrowing String,
        of id: borrowing StructID,
        for use: borrowing NameUse,
    ) -> InstanceMember? {
        // Look among the kind that the use prefers first.
        let methods = methods(named: name, of: .named(.structure(copy id)))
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
        guard let structure = types.structure(.named(.structure(copy id))) else {
            return nil
        }

        // Find the field by the name it declares.
        return structure.fieldIndex(named: name).map { .field(index: $0, structure.fields[$0]) }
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
