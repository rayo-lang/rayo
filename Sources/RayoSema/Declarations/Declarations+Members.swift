import RayoCheckedModule

extension Declarations {
    /// What `name` finds among the members of a value of `type`, or nil where such a value has none of the name. Where
    /// a field shares the name with a function, a call finds the functions, and any other use the field. Where the use
    /// finds nothing that it can have, it may mean a member that failed.
    func instanceMember(
        named name: borrowing String,
        of type: borrowing RayoType,
        for use: borrowing NameUse,
    ) -> InstanceMember? {
        // Find the member that the type has.
        let found = declaredInstanceMember(named: name, of: type, for: use)
        guard mayHaveFailedMember(named: name, of: type) else {
            return found
        }

        // A property can't be called, so a call may mean a method that failed.
        return switch found {
        case .methods?,
            .pointerMethod?,
            .failed?:
            found
        case .field?,
            .count?,
            .pointee?:
            copy use == .call ? .failed : found
        case nil:
            .failed
        }
    }

    /// What `use` finds of `name` among the members of `type` itself, or nil where it has none of the name. A type's
    /// initializers are its members called `init`. Where the type has none of the name, an extension of no known type
    /// may have meant to add it.
    func typeMember(
        named name: borrowing String,
        of type: borrowing RayoType,
        for use: borrowing NameUse,
    ) -> TypeMember? {
        declaredTypeMember(named: name, of: type, for: use)
            ?? (mayHaveFailedMember(named: name, of: type) ? .failed : nil)
    }

    /// `candidates`, the members of `type` called `name` that a call may mean, which tell whether one that failed may
    /// be missing among them.
    func memberCandidates(
        _ candidates: consuming CallCandidates,
        named name: borrowing String,
        of type: borrowing RayoType,
    ) -> CallCandidates {
        var candidates = candidates
        candidates.mayLackFailed = mayHaveFailedMember(named: name, of: type)
        return candidates
    }

    /// What `name` finds as `instanceMember` does, among the members that are declared for `type` alone.
    func declaredInstanceMember(
        named name: borrowing String,
        of type: borrowing RayoType,
        for use: borrowing NameUse,
    ) -> InstanceMember? {
        switch copy type {
        case .named(.structure(let id)):
            declaredMember(named: name, of: id, for: use)
        case .array(let count, _) where copy name == "count":
            .count(count)
        case .pointer(let pointee):
            if let member = pointerMember(named: name, pointingTo: pointee) {
                member
            } else {
                members[copy type]?.methods(named: name, for: use)
            }
        case .scalar,
            .array,
            .void:
            members[copy type]?.methods(named: name, for: use)
        }
    }

    /// What `name` finds as `typeMember` does, among the members that are declared for `type` alone.
    func declaredTypeMember(
        named name: borrowing String,
        of type: borrowing RayoType,
        for use: borrowing NameUse,
    ) -> TypeMember? {
        if copy name == TypeMember.initializerName {
            members[copy type, default: DeclaredMembers()].initializers(beside: givenInitializers(of: type), for: use)
        } else {
            members[copy type]?.statics(named: name, for: use)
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
        let methods = members[.named(.structure(copy id))]?.methods(named: name, for: use)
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
