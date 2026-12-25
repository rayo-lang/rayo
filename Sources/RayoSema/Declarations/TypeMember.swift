import RayoCheckedModule

/// What a name finds among the members of a type itself.
enum TypeMember {
    /// The name of a type's initializers among its members, which a call of the type's name reaches too.
    static let initializerName = "init"

    /// The type's initializers, which a call of the type's name or of its `init` reaches.
    enum Initializers {
        /// A struct's primary initializer, which takes the value of each of its fields labeled by the field's name, in
        /// the struct's order.
        case primary(StructID, fields: [Field])
        /// Initializers among which a call chooses by its arguments' labels and types.
        case overloads([Signature])
    }

    /// The type's initializers, under the member name `init`.
    case initializers(Initializers)
    /// An enum's case, the static functions of a struct or an enum, or both, since they may share a name.
    case statics(StaticMembers)
    /// A function or a case whose declaration failed, which was reported there. It might have been the one the use
    /// means, so the use reports nothing more.
    case failed
}

/// The static members of one name that a struct or an enum declares.
struct StaticMembers {
    var enumCase: CaseMember?
    var functions: [Signature]

    /// What a call of the name chooses among.
    var candidates: CallCandidates {
        guard let enumCase else {
            return CallCandidates(functions)
        }
        return enumCase.isEmpty
            ? CallCandidates(functions, sharingNameWithEmptyCase: true)
            : CallCandidates([enumCase.signature] + functions)
    }
}

/// A case of an enum, as a member of its type.
struct CaseMember {
    /// The case's place among the enum's cases, which is its tag.
    let index: Int
    let declared: EnumCase
    /// The function that makes a value of the case from its payload.
    let signature: Signature

    /// Whether the case has no payload, and so is a value, which can't be called.
    var isEmpty: Bool { declared.payload.isEmpty }
}
