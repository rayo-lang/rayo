import RayoCheckedModule
import RayoDiagnostics
import RayoSource

/// An implicit member, such as `.init(repeating: 0)`: its name, and the arguments of the call where it is called, each
/// checked on its own.
struct ImplicitMember {
    var name: String
    /// Where the source writes the `.` and the name.
    var nameRange: SourceLocation
    /// The call's arguments, or nil where the member isn't called.
    var arguments: [PrecheckedArgument]?
    /// Where the source writes the member, with the call's arguments where it is called.
    var range: SourceLocation

    /// The values of the call's arguments; none where the member isn't called.
    var argumentValues: [CheckedValue] {
        arguments?.map(\.value) ?? []
    }

    /// Whether an expected type can supply an array initializer or enum case.
    static func isSupported(in type: borrowing RayoType) -> Bool {
        if case .named(.structure(let id)) = copy type, case .enumeration = id.kind {
            return true
        }
        if case .array = copy type {
            return true
        }
        return false
    }
}

extension ImplicitMember: TypeWaitingValue {
    /// None: the member names a member of no type until its position gives one.
    var type: RayoType? { nil }

    /// None, for the same reason.
    var defaultType: RayoType? { nil }

    /// The signature of the case the member names of `type`, or nil where `type` has no such case.
    fileprivate func caseSignature(
        in type: borrowing RayoType,
        among declarations: borrowing Declarations,
    ) -> Signature? {
        guard case .named(.structure(let id)) = copy type,
              declarations.types.cases(of: id)?.contains(where: { $0.name == name }) == true else {
            return nil
        }
        return declarations.staticFunctions(named: name, of: id).first
    }

    /// Whether the member itself may be one of `type`, an enum, that failed to parse, whose uses report nothing more.
    fileprivate func mayHaveFailed(in type: borrowing RayoType, among declarations: borrowing Declarations) -> Bool {
        guard Self.isSupported(in: type), case .named(.structure(let id)) = copy type else {
            return false
        }
        return declarations.hasFailedMember(named: name, of: id)
    }

    /// Whether the member, or one that an argument names, may be one that failed.
    func namesFailedMember(in type: borrowing RayoType, among declarations: borrowing Declarations) -> Bool {
        if mayHaveFailed(in: type, among: declarations) {
            return true
        }

        // Look in the arguments, as the function the member names takes them.
        let candidates: [Signature] = if let signature = caseSignature(in: type, among: declarations) {
            [signature]
        } else if case .initializers(.overloads(let initializers))? = declarations.member(named: name, of: type) {
            initializers
        } else {
            []
        }
        return candidates.contains { $0.passesFailedMember(among: argumentValues, in: declarations) }
    }

    /// Whether the arguments fit an enum case or an initializer of the expected type.
    func fits(_ type: RayoType, in declarations: Declarations) -> Bool {
        // Nothing says what a member that failed to parse takes.
        if mayHaveFailed(in: type, among: declarations) {
            return true
        }

        // A case is called where it has a payload, and only there.
        if let signature = caseSignature(in: type, among: declarations) {
            guard signature.parameters.isEmpty == (arguments == nil) else {
                return false
            }
            return signature.takesLabels((arguments ?? []).map(\.label)) &&
                signature.takes(argumentValues, in: declarations, where: { _ in true })
        }

        // Any other member is an initializer, which is always called.
        guard Self.isSupported(in: type), let arguments,
              case .initializers(.overloads(let candidates))? = declarations.member(named: name, of: type) else {
            return false
        }
        let labels = arguments.map(\.label)
        return candidates.contains {
            $0.takesLabels(labels) && $0.takes(argumentValues, in: declarations, where: { _ in true })
        }
    }

    func settled(toward type: RayoType?, by expressions: ExpressionChecker) -> CheckedExpr? {
        ImplicitMemberChecker(expressions: expressions).settled(self, toward: type)
    }

    /// Reports the arguments' errors, and not the member's own, whose type the failed expression would have given.
    func reportErrors(by expressions: ExpressionChecker) {
        expressions.reportSettlingErrors(of: argumentValues)
    }
}

/// Settles an implicit member to the member it names of the type its position expects, as the type's members give
/// it. The expected type supplies the enum case or array initializer.
private struct ImplicitMemberChecker {
    let expressions: ExpressionChecker

    private var errors: ErrorList { expressions.module.errors }

    /// Settles `member` to the member of `type` it names, reporting it where `type` is nil or has no such member.
    func settled(_ member: ImplicitMember, toward type: RayoType?) -> CheckedExpr? {
        // A position that gives no type gives no type to find the member in.
        guard let type else {
            return failed(member, reporting: .implicitMemberWithoutType(name: member.name), at: member.nameRange)
        }

        // A member that failed to parse was reported there, so its use fails, tainting its body.
        let declarations = expressions.module.declarations
        if member.mayHaveFailed(in: type, among: declarations) {
            errors.taints.taint()
            expressions.reportSettlingErrors(of: member.argumentValues)
            return nil
        }

        // A case makes a value of its enum from its payload.
        if let signature = member.caseSignature(in: type, among: declarations) {
            if signature.parameters.isEmpty && member.arguments != nil {
                return failed(member, reporting: .calledEmptyCase(name: member.name))
            }
            return CallChecker(expressions: expressions).call(
                among: [signature],
                named: member.name,
                passing: member.arguments ?? [],
                in: member.range,
            )
        }

        // Only an enum or an array has members that can be written without naming the type.
        guard ImplicitMember.isSupported(in: type) else {
            let code = ErrorCode.unsupportedImplicitMember(type: expressions.typeName(of: type))
            return failed(member, reporting: code, at: member.nameRange)
        }

        switch declarations.member(named: member.name, of: type) {
        // The type's initializers make a value of it.
        case .initializers(let initializers)?:
            return initializerCall(member, of: initializers)

        // A property or a method belongs to a value of the type, so it is no implicit member, nor is a name the type
        // lacks.
        case .field?,
            .count?,
            .pointee?,
            .pointerMethod?,
            nil:
            let code = ErrorCode.noSuchMember(type: expressions.typeName(of: type), name: member.name)
            return failed(member, reporting: code, at: member.nameRange)
        }
    }

    /// Checks `member`, which names `initializers`, as a call of one of them.
    private func initializerCall(_ member: ImplicitMember, of initializers: Member.Initializers) -> CheckedExpr? {
        // An initializer makes a value only when it is called.
        guard let arguments = member.arguments else {
            return failed(member, reporting: .uncalledInitializer)
        }
        // An array's `.init(each:)`, which calls a function for each element, is an initializer of the language
        // that rayoc doesn't build, so it is reported as unsupported rather than as a call that fits no initializer.
        if arguments.count == 1, arguments[0].label == "each" {
            return failed(member, reporting: .unsupportedEachInitializer)
        }
        return CallChecker(expressions: expressions)
            .call(initializers, named: ".\(member.name)", passing: arguments, in: member.range)
    }

    /// Reports `code` at `range`, or at the whole member where there is none, settles `member`'s arguments for their
    /// own errors, and returns nil.
    private func failed(
        _ member: ImplicitMember,
        reporting code: ErrorCode,
        at range: SourceLocation? = nil,
    ) -> CheckedExpr? {
        errors.report(code, at: range ?? member.range)
        expressions.reportSettlingErrors(of: member.argumentValues)
        return nil
    }
}
