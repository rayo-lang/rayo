import RayoCheckedModule

/// What a name finds among the members of a type itself.
enum TypeMember {
    /// The name of a type's initializers among its members, which a call of the type's name reaches too.
    static let initializerName = "init"

    /// The type's initializers, under the member name `init`, among which a call chooses by its arguments' labels and
    /// types. A struct's primary initializer and a number type's conversions are among them.
    case initializers([Signature])
    /// An enum's case, the static functions that the type is declared with, or both, since they may share a name.
    case statics(StaticMembers)
    /// A member whose declaration failed, which was reported there. It might have been the one the use means, so
    /// the use reports nothing more.
    case failed

    /// The functions that a call of the member may reach. A case without a payload is none.
    var functions: [Signature] {
        switch self {
        case .initializers(let initializers):
            initializers
        case .statics(let statics):
            statics.candidates.functions
        case .failed:
            []
        }
    }
}

/// The static members of one name that a type is declared with.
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
    var signature: Signature

    /// Whether the case has no payload, and so is a value, which can't be called.
    var isEmpty: Bool { declared.payload.isEmpty }
}
