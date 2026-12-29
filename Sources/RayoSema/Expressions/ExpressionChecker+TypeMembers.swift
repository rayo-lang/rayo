import RayoCheckedModule
import RayoDiagnostics
import RayoSource
import RayoSyntax

extension ExpressionChecker {
    /// Checks `base.member`, which the source writes at `range` and whose base names `type`: the value of one of the
    /// type's cases. Reports any other member, or a name that the type has no member of, in the words for a position
    /// that names a place as `role`, and gives nil.
    func typeMember(
        _ member: borrowing Identifier,
        of type: borrowing RayoType,
        namedBy base: borrowing Expr,
        in range: borrowing SourceLocation,
        as role: borrowing PlaceRole,
    ) -> CheckedExpr? {
        let name = member.text
        switch module.declarations.typeMember(named: name, of: copy type) {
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

        // `self` after a type's name stands for the type itself.
        case nil where name == Keyword.`self`.rawValue:
            let typeName = module.diagnosticText(at: base.unparenthesized.location)
            errors.report(NonPlaceName.type.error(naming: typeName, as: role), at: base.location)
            return nil

        // A call of the type's name reaches its initializers, and the type has no other member of the name.
        case .initializers?,
            nil:
            errors.report(missingTypeMember(named: name, of: type), at: member.location)
            return nil
        }
    }

    /// The error for `name`, which no case or static function of `type` has, where the source looks it up in the type
    /// itself.
    func missingTypeMember(named name: borrowing String, of type: borrowing RayoType) -> ErrorCode {
        let typeName = typeName(of: copy type)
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
