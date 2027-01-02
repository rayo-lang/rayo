import RayoCheckedModule
import RayoDiagnostics
import RayoSource
import RayoSyntax

extension ExpressionChecker {
    /// Checks `Type.member`, which the source writes at `range`, where the name before the dot is that of `type`: the
    /// value of one of the type's cases. Reports any other member, or a name that the type has no member of, and gives
    /// nil. A static function is reported in the words for a position that names a place as `role`.
    func typeMember(
        _ member: borrowing Identifier,
        of type: borrowing RayoType,
        in range: borrowing SourceLocation,
        as role: borrowing PlaceRole,
    ) -> CheckedExpr? {
        let name = member.text
        switch module.declarations.typeMember(named: name, of: copy type, for: .ordinary) {
        // A case is a value, and a static function is only called.
        case .statics(let statics)?:
            guard statics.enumCase != nil else {
                errors.report(NonPlaceName.function.error(naming: name, as: role), at: member.location)
                return nil
            }
            let enumCase = ImplicitMember(name: name, nameRange: member.location, arguments: nil, range: copy range)
            return enumCase.settled(toward: copy type, by: self)

        // A member that failed was reported there, so its use fails, tainting its body.
        case .failed?:
            errors.taint()
            return nil

        // The type's name calls its initializers.
        case .initializers?:
            errors.report(.initializerThroughType(type: typeName(of: copy type)), at: member.location)
            return nil

        // The type itself has no member of the name.
        case nil:
            errors.report(missingTypeMember(named: name, of: type), at: member.location)
            return nil
        }
    }

    /// The error for `name`, which no case, static function or initializer of `type` has, where the source looks it up
    /// in the type itself.
    func missingTypeMember(named name: borrowing String, of type: borrowing RayoType) -> ErrorCode {
        // `self` after a type's name stands for the type itself.
        let typeName = typeName(of: copy type)
        guard copy name != Keyword.`self`.rawValue else {
            return .typeAsValue(name: typeName.description)
        }

        // Any other name may be that of a member of the type's values.
        return switch module.declarations.instanceMember(named: name, of: copy type, for: .call) {
        // A method or a field is reached through a value of the type.
        case .methods?:
            .methodThroughType(name: copy name, type: typeName)
        case .field?:
            .fieldThroughType(name: copy name, type: typeName)

        // The type has no other member that its declaration names, but for a `deinit`, which no code names.
        case .count?,
            .pointee?,
            .pointerMethod?,
            .failed?,
            nil:
            missingMember(
                named: name,
                of: type,
                at: nil,
                otherwise: .noSuchMember(type: typeName, name: copy name),
            )
        }
    }
}
