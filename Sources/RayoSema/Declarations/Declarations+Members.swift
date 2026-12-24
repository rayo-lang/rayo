import RayoCheckedModule

extension Declarations {
    /// The member of `type` called `name`, or nil where `type` has none. A type's initializers are its members called
    /// `init`.
    func member(named name: String, of type: RayoType) -> Member? {
        switch type {
        case .named(.structure(let id)):
            structMember(named: name, of: id)
        case .array(let count, let element):
            arrayMember(named: name, count: count, element)
        case .pointer(let pointee):
            pointerMember(named: name, pointingTo: pointee)
        case .scalar, .void:
            preludeMember(named: name, of: type)
        }
    }

    /// Whether the struct `id` has a field called `name`.
    func hasField(named name: String, of id: StructID) -> Bool {
        types.fields(of: id).contains { $0.name == name }
    }

    /// The member called `name` of a pointer to a value of `pointee`: its `pointee` or one of its methods, which a
    /// pointer to Void lacks, since no value of Void lies at an address.
    private func pointerMember(named name: String, pointingTo pointee: RayoType) -> Member? {
        // Give a pointer to Void no members.
        guard pointee != .void else {
            return nil
        }

        // Find the property first, and then the methods.
        if name == "pointee" {
            return .pointee(pointee)
        }
        guard let method = PointerMethod(named: name) else {
            return nil
        }
        return .pointerMethod(method, pointee: pointee)
    }

    /// The member of the struct `id` called `name`: one of its fields, or its primary initializer.
    private func structMember(named name: String, of id: StructID) -> Member? {
        // Give an enum no fields and no initializer.
        guard id.kind == .structure else {
            return nil
        }

        // Find the initializer by its own name, and a field by the name it declares.
        if name == Member.initializerName {
            return .initializers(.primary(id))
        }
        let fields = types.fields(of: id)
        guard let index = fields.firstIndex(where: { $0.name == name }) else {
            return nil
        }
        return .field(index: index, fields[index])
    }

    /// The member called `name` of the array of `count` values of `element`: its count, or its `init(repeating:)`.
    private func arrayMember(named name: String, count: Int, _ element: RayoType) -> Member? {
        switch name {
        case "count":
            .count(count)
        case Member.initializerName:
            .initializers(.overloads([Signature(fillingArrayOf: count, element)]))
        default:
            nil
        }
    }

    /// The member of the prelude type `type` called `name`: the built-ins that initialize it, where it has any.
    private func preludeMember(named name: String, of type: RayoType) -> Member? {
        // Look for nothing but initializers.
        guard name == Member.initializerName else {
            return nil
        }

        // Give the built-ins that make a value of the type, if any.
        let initializers = Builtin.initializers(of: type).map(Signature.init(of:))
        return initializers.isEmpty ? nil : .initializers(.overloads(initializers))
    }
}
