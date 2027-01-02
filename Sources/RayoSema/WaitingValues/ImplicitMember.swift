import RayoCheckedModule
import RayoDiagnostics
import RayoSource

/// An implicit member, such as `.init(repeating: 0)`: its name, and the arguments of the call where it is called, each
/// checked on its own.
struct ImplicitMember {
    var name: String
    /// Where the source writes the `.` and the name.
    var nameRange: SourceLocation
    /// The call's arguments, none of which failed, or nil where the member isn't called.
    var arguments: [CallArgument]?
    /// Where the source writes the member, with the call's arguments where it is called.
    var range: SourceLocation

    /// The values of the call's arguments; none where the member isn't called.
    var argumentValues: [CheckedValue] {
        arguments?.compactMap(\.value) ?? []
    }

    /// Whether an expected type, one that `declarations` knows, can supply an array initializer or enum case.
    static func isSupported(in type: borrowing RayoType, among declarations: borrowing Declarations) -> Bool {
        // An array has initializers, and an enum has cases.
        if case .array = copy type {
            true
        } else {
            declarations.types.enumeration(type) != nil
        }
    }
}

extension ImplicitMember: TypeWaitingForm {
    /// None: the member names a member of no type until its position gives one.
    var type: RayoType? { nil }

    /// None, for the same reason.
    var defaultType: RayoType? { nil }

    /// How the source uses the member's name.
    fileprivate var use: NameUse { arguments == nil ? .ordinary : .call }

    /// What the member's name finds among the members of `type`, or nil where `type` has none of the name, or where a
    /// member of it can't be written without the type's name. One that failed is found in any type, since its error was
    /// reported. A call finds it only where it fits no other of the name.
    fileprivate func found(in type: borrowing RayoType, among declarations: borrowing Declarations) -> TypeMember? {
        // A call that fits none of the members declared may mean one that failed.
        if use == .call, declarations.mayHaveFailedMember(named: name, of: type) {
            let member = declarations.typeMember(named: name, of: copy type, for: use)
            guard fits(anyOf: member?.functions ?? [], in: declarations) else {
                return .failed
            }
        }

        // Any other call, and any other use, finds what is declared.
        return declared(in: type, among: declarations)
    }

    /// What the member's name finds as `found` does, whether or not a call fits it.
    private func declared(in type: borrowing RayoType, among declarations: borrowing Declarations) -> TypeMember? {
        switch declarations.typeMember(named: name, of: copy type, for: use) {
        case .failed?:
            .failed
        // Of the initializers, only an array's are called without the type's name.
        case .initializers(let initializers)?:
            if case .array = copy type {
                .initializers(initializers)
            } else {
                nil
            }
        case let member:
            Self.isSupported(in: type, among: declarations) ? member : nil
        }
    }

    /// Whether the arguments fit one of `functions`.
    private func fits(anyOf functions: borrowing [Signature], in declarations: borrowing Declarations) -> Bool {
        let labels = arguments?.map(\.label) ?? []
        let paired = functions.compactMap { PairedCandidate($0, passing: labels, argumentValues) }
        return paired.contains { $0.fitsTypes(in: declarations) }
    }

    /// Whether the member, or one that an argument names, may be one that failed.
    func namesFailedMember(in type: borrowing RayoType, among declarations: borrowing Declarations) -> Bool {
        // Find the functions that may take the arguments.
        let candidates: [Signature]
        switch found(in: type, among: declarations) {
        case .failed?:
            return true
        case .statics(let statics)?:
            candidates = statics.enumCase.map { [$0.signature] } ?? []
        case .initializers(let initializers)?:
            candidates = initializers
        case nil:
            candidates = []
        }

        // Look in the arguments, as those functions take them.
        let labels = arguments?.map(\.label) ?? []
        let paired = candidates.compactMap { PairedCandidate($0, passing: labels, argumentValues) }
        return paired.contains { $0.passesFailedMember(in: declarations) }
    }

    /// Whether the arguments fit an enum case or an initializer of the expected type, or may fit one that failed in it.
    /// One of a type that isn't known counts only where the expected type has no member of the name.
    func fits(_ type: borrowing RayoType, in declarations: borrowing Declarations) -> Bool {
        // Nothing says what a member whose declaration failed takes.
        if use == .call, declarations.hasFailedMember(named: name, of: type) {
            return true
        }

        // Find the functions that may take the arguments.
        let candidates: [Signature]
        switch declared(in: type, among: declarations) {
        case .failed?:
            return true

        // A case is called where it has a payload, and only there.
        case .statics(let statics)?:
            guard let enumCase = statics.enumCase, enumCase.isEmpty == (arguments == nil) else {
                return false
            }
            candidates = [enumCase.signature]

        // An initializer is always called.
        case .initializers(let initializers)? where arguments != nil:
            candidates = initializers

        case .initializers?,
            nil:
            return false
        }

        // Fit the arguments to one of the functions the member may call.
        return fits(anyOf: candidates, in: declarations)
    }

    func settled(toward type: borrowing RayoType?, by expressions: borrowing ExpressionChecker) -> CheckedExpr? {
        ImplicitMemberChecker(expressions: copy expressions).settled(self, toward: type)
    }

    /// Reports the arguments' errors, and not the member's own, whose type the failed expression would have given.
    func reportErrors(by expressions: borrowing ExpressionChecker) {
        expressions.reportSettlingErrors(of: argumentValues)
    }
}

/// Settles an implicit member to the member it names of the type its position expects, as the type's members give
/// it. The expected type supplies the enum case or array initializer.
private struct ImplicitMemberChecker {
    let expressions: ExpressionChecker

    private var errors: BodyErrors { expressions.errors }

    /// Settles `member` to the member of `type` it names, reporting it where `type` is nil or has no such member.
    func settled(_ member: borrowing ImplicitMember, toward type: borrowing RayoType?) -> CheckedExpr? {
        // A position that gives no type gives no type to find the member in.
        guard let type = copy type else {
            return failed(member, reporting: .implicitMemberWithoutType(name: member.name), at: member.nameRange)
        }

        // Make a value by what the name finds.
        switch member.found(in: type, among: expressions.module.declarations) {
        // A member that failed was reported there, so its use fails, tainting its body.
        case .failed?:
            errors.taint()
            expressions.reportSettlingErrors(of: member.argumentValues)
            return nil

        // The type's initializers make a value of it.
        case .initializers(let initializers)?:
            return initializerCall(member, of: initializers)

        // A case makes a value of its enum from its payload, unless it has none and the member calls a static function
        // of the name.
        case .statics(let statics)?:
            guard let enumCase = statics.enumCase, !calls(member, functionAmong: statics) else {
                return staticFunction(member, of: type)
            }
            return value(of: enumCase, namedBy: member)

        // The type has no member of the name, or none that can be written without naming the type.
        case nil:
            return missing(member, in: type)
        }
    }

    /// Checks `member`, which names `enumCase`, as the value of the case, made from its payload where it has one.
    private func value(of enumCase: borrowing CaseMember, namedBy member: borrowing ImplicitMember) -> CheckedExpr? {
        // A case without a payload is a value, which takes no arguments.
        if enumCase.isEmpty && member.arguments != nil {
            return failed(member, reporting: .calledEmptyCase(name: member.name))
        }

        // Call the case with its payload.
        return CallChecker(expressions: expressions).call(
            among: [enumCase.signature],
            named: member.name,
            passing: member.arguments ?? [],
            in: member.range,
        )
    }

    /// Whether `member` is called, and the call means a static function among `statics` in place of a case without a
    /// payload.
    private func calls(_ member: borrowing ImplicitMember, functionAmong statics: borrowing StaticMembers) -> Bool {
        let candidates = statics.candidates
        guard candidates.shareNameWithEmptyCase, let arguments = member.arguments else {
            return false
        }
        return !candidates.meanEmptyCase(passing: arguments.count)
    }

    /// Reports `member`, which names a static function of `type`, and returns nil. A function is no value, and a call
    /// of one has to name its type.
    private func staticFunction(_ member: borrowing ImplicitMember, of type: borrowing RayoType) -> CheckedExpr? {
        let code: ErrorCode = if member.arguments == nil {
            .functionAsValue(name: member.name)
        } else {
            .unsupportedImplicitStaticCall(name: member.name, type: expressions.typeName(of: copy type))
        }
        return failed(member, reporting: code, at: member.nameRange)
    }

    /// Reports that `type` has no member that `member` may name, and returns nil.
    private func missing(_ member: borrowing ImplicitMember, in type: borrowing RayoType) -> CheckedExpr? {
        // Only an enum or an array has members that can be written without naming the type, an enum's initializers
        // left out.
        let declarations = expressions.module.declarations
        let typeName = expressions.typeName(of: copy type)
        let code: ErrorCode = if !ImplicitMember.isSupported(in: type, among: declarations) {
            .unsupportedImplicitMember(type: typeName)
        } else if case .initializers? = declarations.typeMember(named: member.name, of: copy type, for: member.use) {
            .initializerThroughType(type: typeName)
        } else {
            expressions.missingTypeMember(named: member.name, of: type)
        }
        return failed(member, reporting: code, at: member.nameRange)
    }

    /// Checks `member`, which names `initializers`, as a call of one of them.
    private func initializerCall(
        _ member: borrowing ImplicitMember,
        of initializers: borrowing [Signature],
    ) -> CheckedExpr? {
        // An initializer makes a value only when it is called.
        guard let arguments = member.arguments else {
            return failed(member, reporting: .uncalledInitializer)
        }

        // An array's `.init(each:)`, which calls a function for each element, is an initializer of the language
        // that rayoc doesn't build, so it is reported as unsupported rather than as a call that fits no initializer.
        if arguments.count == 1, arguments[0].label == "each" {
            return failed(member, reporting: .unsupportedEachInitializer)
        }

        // Call the initializer that the arguments fit.
        return CallChecker(expressions: expressions).call(
            among: initializers,
            named: ".\(member.name)",
            passing: arguments,
            in: member.range,
        )
    }

    /// Reports `code` at `range`, or at the whole member where there is none, settles `member`'s arguments for their
    /// own errors, and returns nil.
    private func failed(
        _ member: borrowing ImplicitMember,
        reporting code: consuming ErrorCode,
        at range: consuming SourceLocation? = nil,
    ) -> CheckedExpr? {
        // Report the member's error first.
        errors.report(code, at: range ?? member.range)

        // Report its arguments' own.
        expressions.reportSettlingErrors(of: member.argumentValues)
        return nil
    }
}
