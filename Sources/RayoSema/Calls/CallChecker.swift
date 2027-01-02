import RayoCheckedModule
import RayoDiagnostics
import RayoSource
import RayoSyntax

/// Checks a call: which function or initializer of a type its callee reaches, and its arguments against that
/// function's parameters.
struct CallChecker {
    /// A function that a call reaches, and the call's arguments, checked against its parameters.
    private typealias Match = (signature: Signature, arguments: [CheckedExpr])

    /// An argument as an error that names the call's arguments spells it.
    private typealias TypedArgument = (label: String?, type: RayoType, convention: ParameterConvention)

    let expressions: ExpressionChecker

    private var errors: BodyErrors { expressions.errors }
    private var declarations: Declarations { expressions.module.declarations }

    /// Checks `callee(arguments)`. Every argument is checked, whether or not the call reaches a function or a type.
    /// A call of an implicit member waits for its position to give the type whose member it calls.
    func call(
        _ callee: borrowing Expr,
        _ arguments: borrowing [Argument],
        in range: borrowing SourceLocation,
    ) -> CheckedValue? {
        // Take the name that the call is made by.
        guard case .name(let qualification, let identifier) = callee.kind else {
            preconditionFailure("a call requires a name")
        }

        // The qualification determines where to look up the function.
        let name = identifier.text
        return switch qualification {
        case .unqualified:
            call(named: name, at: callee.location, arguments, in: range).map { .typed($0) }

        case .explicit(let base):
            // Only the statement that makes an initializer's `self` calls `self.init`.
            if callee.namesInitializerOfSelf {
                reachingNothing(reporting: .misplacedSelfInit, at: callee.location, passing: checked(arguments))
                    .map { .typed($0) }
            } else if let type = expressions.names.type(namedBy: base) {
                staticCall(named: name, at: identifier.location, of: type, passing: checked(arguments), in: range)
                    .map { .typed($0) }
            } else {
                memberCall(
                    named: name,
                    at: identifier.location,
                    of: base,
                    calledAt: callee.location,
                    passing: arguments,
                    in: range,
                )
            }

        case .implicit:
            implicitMemberCall(named: name, at: callee.location, passing: arguments, in: range)
        }
    }

    /// Checks `name(arguments)`, where the source writes `name` at `nameRange`.
    private func call(
        named name: borrowing String,
        at nameRange: borrowing SourceLocation,
        _ arguments: borrowing [Argument],
        in range: borrowing SourceLocation,
    ) -> CheckedExpr? {
        switch expressions.names.lookUp(name, at: nameRange, for: .call) {
        // A type's name calls one of the type's initializers.
        case .type(let type):
            typeCall(of: type, named: name, at: nameRange, passing: arguments, in: range)

        // The name's functions are the call's candidates, and a method among them is called on the body's `self`.
        case .functions(let candidates):
            call(
                among: candidates,
                writtenAs: name,
                at: nameRange,
                named: name,
                passing: checked(arguments),
                in: range,
                receiver: expressions.names.selfPlace(at: nameRange),
            )

        // `ptr(to:)` takes the address of the place its argument names, whose type picks its signatures.
        case .addressBuiltin:
            addressCall(passing: arguments, in: range)

        // A local or a field of `self` can't be called, and a call finds a method among the functions.
        case .inScope(.local),
            .instanceField,
            .method:
            reachingNothing(reporting: .notAFunction(name: copy name), at: nameRange, passing: checked(arguments))

        // A local, a function or a struct whose declaration failed was reported there.
        case .inScope(.failed),
            .failed:
            reachingNothing(reporting: nil, at: nameRange, passing: checked(arguments))

        // Nothing has the name.
        case nil:
            reachingNothing(reporting: .notDeclared(name: copy name), at: nameRange, passing: checked(arguments))
        }
    }

    /// Checks `name(arguments)`, where `name`, which the source writes at `nameRange`, stands for `type`, as a call of
    /// one of the type's initializers.
    func typeCall(
        of type: borrowing RayoType,
        named name: borrowing String,
        at nameRange: borrowing SourceLocation,
        passing arguments: borrowing [Argument],
        in range: borrowing SourceLocation,
    ) -> CheckedExpr? {
        // A type without initializers makes no value by a call.
        let initializerName = TypeMember.initializerName
        let initializers: [Signature]
        switch declarations.typeMember(named: initializerName, of: copy type, for: .call) {
        case .initializers(let found)?:
            initializers = found
        // The one the call means failed.
        case .failed?:
            return reachingFailed(passing: checked(arguments))
        case .statics?,
            nil:
            let code = ErrorCode.noSuchMember(type: expressions.typeName(of: type), name: initializerName)
            return reachingNothing(reporting: code, at: nameRange, passing: checked(arguments))
        }

        // A number type's name called with one unlabeled literal makes the literal a value of the type, so
        // `UInt(-1)` is an error, as `let u: UInt = -1` is, where a conversion would only fail as the program runs.
        // No `init` written in Rayo could take the literal, since the conversions take every number type.
        if initializers.contains(where: \.isBuiltin), let literal = soleLiteral(of: arguments) {
            return self.literal(literal, as: copy type, in: copy range)
        }
        return call(
            among: declarations.memberCandidates(CallCandidates(initializers), named: initializerName, of: type),
            writtenAs: name,
            at: nameRange,
            named: name,
            passing: checked(arguments),
            in: range,
        )
    }

    /// Checks `Type.name(arguments)`, written at `range`, with `name` at `nameRange`: a call of the static function
    /// `name` of `type`.
    private func staticCall(
        named name: consuming String,
        at nameRange: borrowing SourceLocation,
        of type: borrowing RayoType,
        passing arguments: borrowing [CallArgument],
        in range: borrowing SourceLocation,
    ) -> CheckedExpr? {
        // Look the name up among the type's own members.
        switch declarations.typeMember(named: name, of: copy type, for: .call) {
        // The call chooses among the cases and static functions of the name.
        case .statics(let statics)?:
            let calledName = FunctionOwner.staticFunction(of: copy type).qualifying(name)
            return call(
                among: declarations.memberCandidates(statics.candidates, named: name, of: type),
                writtenAs: name,
                at: nameRange,
                named: calledName,
                passing: arguments,
                in: range,
            )

        // A member of the name whose declaration failed might have been the one the call means.
        case .failed?:
            return reachingFailed(passing: arguments)

        // The type's name calls its initializers.
        case .initializers?:
            let code = ErrorCode.initializerThroughType(type: expressions.typeName(of: type))
            return reachingNothing(reporting: code, at: nameRange, passing: arguments)

        // The type has no static member of the name.
        case nil:
            let error = expressions.missingTypeMember(named: name, of: type)
            return reachingNothing(reporting: error, at: nameRange, passing: arguments)
        }
    }

    /// Checks a call of one of `candidates`, whose name the source writes as `written` at `nameRange`, that passes
    /// `arguments`. An error names the function as `name`, and a method is called on `receiver`. Reports a call that
    /// means a case without a payload, which is a value and can't be called.
    func call(
        among candidates: borrowing CallCandidates,
        writtenAs written: borrowing String,
        at nameRange: borrowing SourceLocation,
        named name: borrowing String,
        passing arguments: borrowing [CallArgument],
        in range: borrowing SourceLocation,
        receiver: consuming TypedPlace? = nil,
    ) -> CheckedExpr? {
        // A call that fits no candidate may mean a declaration that failed, which was reported there.
        if candidates.mayLackFailed, !fits(arguments, anyOf: candidates.functions) {
            return reachingFailed(passing: arguments)
        }

        // A call that means a case without a payload is reported.
        guard !candidates.meanEmptyCase(passing: arguments.count) else {
            let code = ErrorCode.calledEmptyCase(name: copy written)
            return reachingNothing(reporting: code, at: copy nameRange, passing: copy arguments)
        }

        // Call the candidate that the arguments fit.
        return call(
            among: candidates.functions,
            named: copy name,
            passing: copy arguments,
            in: copy range,
            receiver: receiver,
        )
    }

    /// Checks `base.name(arguments)`, written at `range`, with `name` at `nameRange` and `base.name` at `calleeRange`:
    /// a method written in Rayo, a pointer's method, or a member that can't be called. The base is worked out as a
    /// place first, which the method then takes as it takes `self`.
    private func memberCall(
        named name: borrowing String,
        at nameRange: borrowing SourceLocation,
        of base: borrowing Expr,
        calledAt calleeRange: borrowing SourceLocation,
        passing arguments: borrowing [Argument],
        in range: borrowing SourceLocation,
    ) -> CheckedValue? {
        // A base that failed was reported, and gives no type to find the member in.
        guard let receiver = expressions.place(base, as: .value) else {
            reportErrors(of: arguments, passedToMethod: name)
            return nil
        }

        // A value of a type that may have methods written in Rayo is the receiver of one of them.
        switch receiver.type {
        case .named,
            .scalar:
            return methodCall(
                named: name,
                at: nameRange,
                on: receiver,
                calledAt: calleeRange,
                passing: checked(arguments),
                in: range,
            ).map { .typed($0) }
        case .array,
            .pointer,
            .void:
            break
        }

        // Any other type's member is called on the base's value.
        guard let value = expressions.value(at: receiver, writtenAt: base.location) else {
            reportErrors(of: arguments, passedToMethod: name)
            return nil
        }

        // Call the member, or report why it can't be called.
        let call = switch declarations.instanceMember(named: name, of: value.type, for: .call) {
        // A pointer's method takes the pointer the call is made through.
        case .pointerMethod(let method, let pointee)?:
            pointerMethodCall(method, of: value, pointingTo: pointee, passing: arguments, in: range)
        // A property gives a value, which can't be called.
        case .field?,
            .count?,
            .pointee?:
            reachingNothing(reporting: .notAFunction(name: copy name), at: nameRange, passing: checked(arguments))
        // An extension that failed may have meant to add the method, and was reported there.
        case .failed?:
            reachingFailed(passing: checked(arguments))
        // No code adds methods to such a type, so it has no member of the name.
        case .methods?,
            nil:
            missingMethodCall(
                named: name,
                at: nameRange,
                of: value.type,
                calledAt: calleeRange,
                passing: checked(arguments),
            )
        }
        return call.map { .typed($0) }
    }

    /// Checks `receiver.name(arguments)`, written at `range`, with `name` at `nameRange` and `receiver.name` at
    /// `calleeRange`: a call of one of the methods `name` that the type of `receiver` is declared with. Reports a
    /// field, a static function, a case or nothing of that name.
    private func methodCall(
        named name: borrowing String,
        at nameRange: borrowing SourceLocation,
        on receiver: consuming TypedPlace,
        calledAt calleeRange: borrowing SourceLocation,
        passing arguments: borrowing [CallArgument],
        in range: borrowing SourceLocation,
    ) -> CheckedExpr? {
        // Find what the name means among the members of the receiver's type.
        let type = receiver.type
        switch declarations.instanceMember(named: name, of: type, for: .call) {
        // The call chooses among the methods of the name.
        case .methods(let methods)?:
            return call(
                among: declarations.memberCandidates(CallCandidates(methods), named: name, of: type),
                writtenAs: name,
                at: nameRange,
                named: name,
                passing: arguments,
                in: range,
                receiver: receiver,
            )

        // A member of the name whose declaration failed might have been the one the call means.
        case .failed?:
            return reachingFailed(passing: arguments)

        // A property gives a value, which can't be called. A struct's are its fields.
        case .field?,
            .count?,
            .pointee?,
            .pointerMethod?:
            return reachingNothing(reporting: .notAFunction(name: copy name), at: nameRange, passing: arguments)

        case nil:
            break
        }

        // A case or a static function is called through the type, which has no other member of the name.
        let typeName = expressions.typeName(of: type)
        guard case .statics? = declarations.typeMember(named: name, of: type, for: .call) else {
            let code = ErrorCode.noSuchMember(type: typeName, name: copy name)
            let error = expressions.missingMember(named: name, of: type, at: receiver.place, otherwise: code)
            return reachingNothing(reporting: error, at: nameRange, passing: arguments)
        }
        let code = ErrorCode.staticMemberThroughValue(name: copy name, type: typeName)
        return reachingNothing(reporting: code, at: calleeRange, passing: arguments)
    }

    /// Reports the errors of each of `arguments`, which a failed call passes to the method `name`. A method called
    /// `cast` is a pointer's or, where the value it is called on failed, may be one, so a type passed to it is resolved
    /// as a cast's target.
    private func reportErrors(of arguments: borrowing [Argument], passedToMethod name: borrowing String) {
        // Check each argument on its own, a cast's types as targets.
        let isCast = copy name == PointerMethod.cast.name
        for argument in copy arguments {
            if isCast, Self.typeName(writtenAs: argument.value) != nil {
                _ = castTarget(argument.value)
            } else {
                reportErrors(of: checked([argument]))
            }
        }
    }

    /// Reports a call of `name`, written at `nameRange`, through a value of `type`, which has no method of that name,
    /// with the errors of each argument.
    private func missingMethodCall(
        named name: borrowing String,
        at nameRange: borrowing SourceLocation,
        of type: borrowing RayoType,
        calledAt calleeRange: borrowing SourceLocation,
        passing arguments: borrowing [CallArgument],
    ) -> CheckedExpr? {
        // The type tells which error the call gets, and where.
        let typeName = expressions.typeName(of: type)
        let (code, range): (ErrorCode, SourceLocation) = switch type {
        // A pointer has methods, so it lacks only this one, as it would lack a property of the name.
        case .pointer:
            (.noSuchMember(type: typeName, name: copy name), copy nameRange)
        // No other type here has a method, so the whole call is in error.
        case .scalar,
            .void,
            .named,
            .array:
            (.noMethods(type: typeName), copy calleeRange)
        }

        // Report it, with each argument's own errors.
        return reachingNothing(reporting: code, at: range, passing: arguments)
    }

    /// Checks `receiver.method(arguments)`, a call that the source writes at `range` of a method of `receiver`, a
    /// pointer to a value of `pointee`.
    private func pointerMethodCall(
        _ method: borrowing PointerMethod,
        of receiver: borrowing CheckedExpr,
        pointingTo pointee: borrowing RayoType,
        passing arguments: borrowing [Argument],
        in range: borrowing SourceLocation,
    ) -> CheckedExpr? {
        // Report a method that needs `unsafe` where the call isn't in any.
        if method.needsUnsafe {
            expressions.requireUnsafe(for: method.operation, at: range)
        }

        // Check the call by the kind of the method.
        return switch method {
        case .advanced, .distance:
            steppingCall(method, over: pointee, on: receiver, passing: checked(arguments), in: range)
        case .cast:
            castCall(on: receiver, pointingTo: pointee, passing: arguments, in: range)
        }
    }

    /// Checks `receiver.method(arguments)`, a call that the source writes at `range` of `method`, which steps from one
    /// value of `pointee`, the receiver's, to the next. Such values must take memory, or every step would stay where
    /// it is.
    private func steppingCall(
        _ method: borrowing PointerMethod,
        over pointee: borrowing RayoType,
        on receiver: borrowing CheckedExpr,
        passing arguments: borrowing [CallArgument],
        in range: borrowing SourceLocation,
    ) -> CheckedExpr? {
        // Find the built-in that steps over values of the pointee's type.
        guard let builtin = method.builtin(pointingTo: pointee) else {
            preconditionFailure("a cast takes a type, and steps over no values")
        }

        // A pointee that takes no memory was reported.
        guard expressions.takesMemory(pointee, for: method.operation, at: range) else {
            return reachingNothing(reporting: nil, at: range, passing: arguments)
        }

        // Call the built-in on the receiver.
        return call(
            among: [Signature(of: builtin, calledOn: copy receiver)],
            named: method.name,
            passing: arguments,
            in: range,
        )
    }

    /// Checks `receiver.cast(to: T.self)`, a call that the source writes at `range`, which gives the address of
    /// `receiver`, a pointer to a value of `pointee`, as a pointer to a value of `T`. Its argument names a type, which
    /// is no value, so it is checked as a type, and the type picks the call's signature.
    private func castCall(
        on receiver: borrowing CheckedExpr,
        pointingTo pointee: borrowing RayoType,
        passing arguments: borrowing [Argument],
        in range: borrowing SourceLocation,
    ) -> CheckedExpr? {
        // Report a call that doesn't pass one argument.
        let method = PointerMethod.cast
        guard arguments.count == 1 else {
            let code = ErrorCode.argumentCount(name: method.name, takes: ArgumentCount(1), passes: arguments.count)
            errors.report(code, at: copy range)
            reportErrors(of: arguments, passedToMethod: method.name)
            return nil
        }

        // A label other than `to` is reported, and fails the call once the type is checked.
        let argument = arguments[0]
        let isLabeledRight = argument.label == "to"
        if !isLabeledRight {
            let code = ErrorCode.argumentLabel(expected: .label("to"), found: ArgumentLabel(argument.label))
            errors.report(code, at: argument.location)
        }

        // A target that names no type a pointer can point to was reported.
        guard let target = castTarget(argument.value), isLabeledRight else {
            return nil
        }

        // Call the cast, whose signature the types of both pointers give.
        let signature = Signature(of: .cast(from: copy pointee, to: target), calledOn: copy receiver)
        return call(among: [signature], named: method.name, passing: [], in: range)
    }

    /// The type that `target` names as `T.self`, which a cast's pointer points to a value of, or nil after reporting
    /// a target that is no type, or is Void, which no pointer points to.
    private func castTarget(_ target: borrowing Expr) -> RayoType? {
        // Report a target that isn't written as a type.
        guard let (name, nameRange) = Self.typeName(writtenAs: target) else {
            errors.report(.typeValueExpected(operation: PointerMethod.cast.operation), at: target.location)
            return nil
        }

        // The type is resolved as a pointer type's pointee is, which reports Void there too. One whose declaration
        // failed was reported there, and taints the body.
        let pointer = TypeExpr.pointer(.named(name, location: nameRange), location: target.location)
        let resolved = declarations.resolve(pointer, insideBodyOf: expressions.names.owner, reporting: errors)
        guard case .pointer(let pointee)? = resolved else {
            errors.taint()
            return nil
        }
        return pointee
    }

    /// The name that `expr` writes as `Name.self`, and where it writes it, or nil where `expr` is anything else.
    private static func typeName(writtenAs expr: borrowing Expr) -> (name: String, range: SourceLocation)? {
        // Only `self` after an unqualified name writes a type.
        guard case .name(.explicit(let base), let member) = expr.unparenthesized.kind,
              member.text == Keyword.`self`.rawValue,
              let name = base.unparenthesized.unqualifiedName else {
            return nil
        }

        // The base is the type's name.
        return (name.text, base.location)
    }

    /// Checks `.name(arguments)`, where the source writes `.name` at `nameRange`, with each argument checked on its
    /// own, since the member that takes them is known only once the call's position gives its type.
    private func implicitMemberCall(
        named name: borrowing String,
        at nameRange: borrowing SourceLocation,
        passing arguments: borrowing [Argument],
        in range: borrowing SourceLocation,
    ) -> CheckedValue? {
        // An argument that fails leaves no call to wait for a type.
        let checked = checked(arguments)
        guard values(of: checked) != nil else {
            return nil
        }

        // The member's position settles the call.
        return .waiting(.implicitMember(ImplicitMember(
            name: copy name,
            nameRange: copy nameRange,
            arguments: checked,
            range: copy range,
        )))
    }

    /// Checks `ptr(to: place)`, a call of the prelude's `ptr(to:)`. Its forms take a place lent shared and one lent
    /// for change, of the type that the argument's place binds, so the argument is checked on its own first. The
    /// compiler can't check what code does with the address, so only `unsafe` code takes one.
    private func addressCall(
        passing arguments: borrowing [Argument],
        in range: borrowing SourceLocation,
    ) -> CheckedExpr? {
        // Report a call outside `unsafe`, and check the arguments on their own. One that fails leaves no call to
        // choose a form for.
        expressions.requireUnsafe(for: "\(Builtin.addressName)(to:)", at: range)
        let checked = checked(arguments, by: expressions.addressedValue(of:))
        guard let values = values(of: checked) else {
            return nil
        }

        // A call that passes no argument binds no type, and is reported as passing too few. An argument that settles
        // to no type, such as `[]`, reports that as it settles.
        guard let value = values.first else {
            errors.report(.argumentCount(name: Builtin.addressName, takes: ArgumentCount(1), passes: 0), at: copy range)
            return nil
        }
        guard let pointee = value.typeOrDefault else {
            _ = expressions.settled(value, toward: nil, at: .operand)
            reportErrors(of: Array(checked.dropFirst()))
            return nil
        }

        // The address's type nests the place's in a pointer. One past the limit fails the call.
        let limit = NestingKind.type.maximumDepth
        guard pointee.typeLevels < limit else {
            errors.report(.addressTooDeep(limit: limit), at: copy range)
            reportErrors(of: checked)
            return nil
        }

        // Call the form that takes the place as the argument lends it.
        let forms = AddressLend.allCases.map { Signature(of: .address(of: pointee, lent: $0)) }
        return call(among: forms, named: Builtin.addressName, passing: checked, in: range)
    }

    /// `arguments`, each with its value checked on its own, but for a type, which waits for the function that the call
    /// reaches.
    private func checked(_ arguments: borrowing [Argument]) -> [CallArgument] {
        checked(arguments) { value in
            isType(value) ? .waiting(.typeValue(TypeValue(expression: value))) : expressions.value(of: value)
        }
    }

    /// Whether `expr` is `T.self`, where `T` names a type.
    private func isType(_ expr: borrowing Expr) -> Bool {
        // Any other expression is a value, or fails as one.
        guard Self.typeName(writtenAs: expr) != nil,
              case .name(.explicit(let base), _) = expr.unparenthesized.kind else {
            return false
        }

        // A name before `.self` may be a local's, or nothing's.
        return expressions.names.type(namedBy: base) != nil
    }

    /// `arguments`, which a call passes to one of `candidates`, with each type among them refused, unless a candidate
    /// has a parameter whose type isn't known. That one might have taken a type, so each type then waits for the
    /// parameter it goes to.
    private func refusingTypes(
        among arguments: borrowing [CallArgument],
        passedToOneOf candidates: borrowing [Signature],
    ) -> [CallArgument] {
        candidates.allSatisfy(\.knowsParameterTypes) ? refusingTypes(among: arguments) : copy arguments
    }

    /// `arguments`, which a call passes to a function whose parameters take values, with each type among them reported
    /// and left without a value.
    private func refusingTypes(among arguments: borrowing [CallArgument]) -> [CallArgument] {
        arguments.map { argument in
            // Any other argument stays as it is.
            guard case .waiting(.typeValue(let type))? = argument.value else {
                return argument
            }

            // Report the type, which fails the argument.
            type.report(by: expressions)
            return CallArgument(label: argument.label, location: argument.location, value: nil)
        }
    }

    /// `arguments`, each with its value checked by `check`.
    private func checked(
        _ arguments: borrowing [Argument],
        by check: borrowing (Expr) -> CheckedValue?,
    ) -> [CallArgument] {
        arguments.map { argument in
            CallArgument(label: argument.label, location: argument.location, value: check(argument.value))
        }
    }

    /// Checks a call that reaches no function or struct: reports `error`, where there is one, at `range`, and the
    /// errors of each of `arguments`, and returns nil.
    private func reachingNothing(
        reporting error: consuming ErrorCode?,
        at range: borrowing SourceLocation,
        passing arguments: borrowing [CallArgument],
    ) -> CheckedExpr? {
        // A name whose declaration failed comes with no error, since its error was reported there.
        if let error {
            errors.report(error, at: copy range)
        }

        // No parameter takes the arguments, so they settle for their own errors.
        reportErrors(of: arguments)
        return nil
    }

    /// Checks a call that may mean a declaration that failed, which was reported there: reports only the errors of each
    /// of `arguments`, and returns nil.
    private func reachingFailed(passing arguments: borrowing [CallArgument]) -> CheckedExpr? {
        // The call fails with no error of its own, so its body is marked as one that has failed.
        errors.taint()
        reportErrors(of: arguments)
        return nil
    }

    /// Checks a call of one of `candidates`, which the source names as `name`, that passes `arguments`. A method
    /// among them is called on `receiver`, which a call that can reach one gives.
    func call(
        among candidates: borrowing [Signature],
        named name: borrowing String,
        passing arguments: borrowing [CallArgument],
        in range: borrowing SourceLocation,
        receiver: consuming TypedPlace? = nil,
    ) -> CheckedExpr? {
        // A call might have meant any of the candidates, so one whose declaration failed, which was reported there,
        // taints the body.
        if candidates.contains(where: \.hasFailed) {
            errors.taint()
        }

        // A call whose arguments fit no candidate was reported.
        let values = refusingTypes(among: arguments, passedToOneOf: candidates)
        guard let match = match(values, among: candidates, named: name, in: range) else {
            return nil
        }

        // Report a function that needs `unsafe` where the call isn't in any.
        if match.signature.isUnsafe {
            expressions.requireUnsafe(for: match.signature.labeledName, at: range)
        }

        // A result type that isn't known was reported in the function that gives it, or here as a cycle, and a
        // receiver the method can't take as it takes `self` was reported.
        guard let result = expressions.functions.result(of: match.signature, calledAt: range, reporting: errors),
              let target = target(of: match.signature, on: receiver) else {
            return nil
        }

        // A call that copies its value into each element of an array needs one that can be copied.
        if case .filledArray = target {
            let repeated = match.arguments[0]
            guard expressions.canCopy(repeated.type, at: repeated.range) else {
                return nil
            }
        }

        // Give the value that the call makes.
        let call = target.call(passing: match.arguments, to: match.signature)
        return CheckedExpr(kind: call, type: result, range: copy range)
    }

    /// What a call of the function `signature` declares does: for a method, a call with `receiver` passed as the
    /// method takes `self`, or nil after reporting a receiver it can't take so.
    private func target(of signature: borrowing Signature, on receiver: consuming TypedPlace?) -> CallTarget? {
        // A function that isn't a method takes no receiver.
        guard case .methods(_, let convention) = signature.namespace else {
            return signature.target
        }
        guard let receiver, case .callee(.function(let id)) = signature.target else {
            preconditionFailure("only a call that names a receiver, or a body with a 'self', reaches a method")
        }

        // Pass the receiver as the method takes `self`.
        let passed = receiverArgument(passing: receiver, as: convention)
        return passed.map { .writtenMethod(id, receiver: $0) }
    }

    /// What a method's call passes for `receiver`, the place the call is made on, to a method that takes `self` as
    /// `convention`, or nil after reporting a receiver it can't take so: a place that can't change, for a `mutating`
    /// method, and a part of a temporary.
    private func receiverArgument(
        passing receiver: consuming TypedPlace,
        as convention: borrowing ParameterConvention,
    ) -> CheckedArgument? {
        // Take the receiver's place and type apart.
        let (place, type) = receiver

        // A temporary is a receiver whole alone: a part of one is no place a method reaches. A `mutating` call on one
        // is left to the changeability check below, whose error says why changing a temporary does nothing.
        if place.liesInTemporary, !place.steps.isEmpty, convention != .mutable {
            errors.report(.temporaryPartReceiver, at: place.range)
            return nil
        }

        // Pass the place the way the method takes `self`.
        switch convention {
        // A plain method borrows the place, which may be a temporary that ends with the statement.
        case .borrowed:
            return .borrowed(CheckedExpr(kind: .place(place, .lend), type: type, range: place.range))

        // A `mutating` method changes the place where it is, so the place must be changeable.
        case .mutable:
            if let refusal = expressions.refusal(of: .lend, to: place) {
                errors.report(refusal.error, at: refusal.range)
                return nil
            }
            return .mutable(place)

        // A `consuming` method takes the value: a temporary's whole, or the place's, copied or moved out. The ownership
        // checks refuse a move where the place can't be moved from, as one that a branch lends can't.
        case .owned:
            // An `unsafe` around a part of a call's result gives the part up no more than the part alone does.
            if place.partOfTemporary?.liesInOwnedTemporary == true {
                errors.report(.temporaryPartReceiver, at: place.range)
                return nil
            }

            // Take the value from where it lies.
            if place.steps.isEmpty, case .temporary(let value) = place.root, !value.lendsPlace {
                return .owned(value)
            }
            let bare = BarePlace(place: place, placeType: type, range: place.range)
            return expressions.given(bare, to: .consumedReceiver).map { .owned($0) }
        }
    }

    /// Returns the number literal passed as the only unlabeled argument.
    private func soleLiteral(of arguments: borrowing [Argument]) -> Expr? {
        // Any other arguments pass no sole literal.
        guard arguments.count == 1, let argument = arguments.first, argument.label == nil else {
            return nil
        }

        // The argument counts only where it is a number literal.
        return argument.value.numberLiteral == nil ? nil : argument.value
    }

    /// Checks `literal` as a value of `type`, which the call at `range` makes it.
    private func literal(
        _ literal: borrowing Expr,
        as type: consuming RayoType,
        in range: consuming SourceLocation,
    ) -> CheckedExpr? {
        // A literal that the type can't hold was reported.
        guard let value = expressions.check(literal, expecting: Expectation(copy type, at: .operand)) else {
            return nil
        }

        // The call is the literal's value, at the call's own range.
        return CheckedExpr(kind: value.kind, type: type, range: range)
    }

    /// The one of `candidates`, which the source names as `name`, that `arguments` fit, with the arguments checked
    /// against its parameters.
    private func match(
        _ arguments: borrowing [CallArgument],
        among candidates: borrowing [Signature],
        named name: borrowing String,
        in range: borrowing SourceLocation,
    ) -> Match? {
        switch candidates.count {
        // Without a candidate, the arguments settle for their own errors.
        case 0:
            reportErrors(of: arguments)
            return nil

        // One candidate is the call's, if the arguments fit its parameters.
        case 1:
            return check(arguments, against: candidates[0], named: name, in: range).map { (candidates[0], $0) }

        // Among overloads, the arguments' labels and types pick one.
        default:
            return pick(among: candidates, named: name, for: arguments, in: range)
        }
    }

    /// Checks `arguments` against `signature`'s parameters, in order, reporting each mismatch. An error names the
    /// signature as `name`, the way the call writes it.
    private func check(
        _ arguments: borrowing [CallArgument],
        against signature: borrowing Signature,
        named name: borrowing String,
        in range: borrowing SourceLocation,
    ) -> [CheckedExpr]? {
        // A struct's primary initializer takes its fields' values, so an error about an argument names the field.
        if case .primaryInitializer(let id) = signature.namespace {
            return InitializerChecker(expressions: expressions)
                .values(of: arguments, givingFieldsOf: id, in: range)
        }

        // A call that passes too few or too many arguments fails, though each argument's own errors are reported.
        guard let pairs = signature.pairing(copy arguments) else {
            let takes = ArgumentCount(signature.parameters.count)
            errors.report(.argumentCount(name: copy name, takes: takes, passes: arguments.count), at: copy range)
            reportErrors(of: arguments)
            return nil
        }

        // Check every argument, so each one's errors are reported, before any failure fails the call.
        let checked = pairs.map { check($0.argument, against: $0.parameter, of: name) }
        let values = checked.compactMap { $0 }
        return values.count == arguments.count ? values : nil
    }

    /// Checks `argument`'s label and value against `parameter`, of the function the call names as `name`.
    private func check(
        _ argument: borrowing CallArgument,
        against parameter: borrowing Parameter,
        of name: borrowing String,
    ) -> CheckedExpr? {
        // A label other than the parameter's is reported, and fails the argument once its value settles.
        let isLabeledRight = argument.label == parameter.label
        if !isLabeledRight {
            let expected = ArgumentLabel(parameter.label)
            let found = ArgumentLabel(argument.label)
            errors.report(.argumentLabel(expected: expected, found: found), at: argument.location)
        }

        // A parameter whose type isn't known was reported where it is declared; the value settles on its own.
        guard let expected = parameter.expectation(calledAs: name, isBorrowedByOverload: false) else {
            expressions.reportSettlingErrors(of: [argument.value])
            return nil
        }
        let value = argument.settled(expecting: expected, by: expressions)
        return isLabeledRight ? value : nil
    }

    /// The one of `candidates`, which the source names as `name`, whose labels and parameter types `arguments` fit,
    /// with the arguments settled to its parameters' types.
    private func pick(
        among candidates: borrowing [Signature],
        named name: borrowing String,
        for arguments: borrowing [CallArgument],
        in range: borrowing SourceLocation,
    ) -> Match? {
        // Where an argument failed, no candidate can be picked.
        guard let values = values(of: arguments) else {
            return nil
        }

        // Pick the one candidate that the arguments' labels and values fit.
        let labels = arguments.map(\.label)
        let fitting = fitting(candidates, passing: labels, values)
        let (remaining, takeWrittenReferences) = remaining(of: fitting, passing: values)

        // No candidate fits, which is reported with the arguments' types, unless one of them may name a member that
        // failed, which was reported there.
        guard !remaining.isEmpty else {
            let paired = candidates.compactMap { PairedCandidate($0, passing: labels, values) }
            if paired.contains(where: { $0.passesFailedMember(in: declarations) }) {
                return reachingFailed(settling: values)
            }
            reportNoMatch(of: name, labels: labels, values: values, in: range)
            return nil
        }

        // A type that waited for a parameter that isn't known fails the call where the other arguments rule out every
        // candidate that has one.
        guard self.values(of: refusingTypes(among: arguments, passedToOneOf: remaining.map(\.signature))) != nil else {
            return nil
        }

        // A parameter whose type failed fits any argument, and an enum fits a case that failed in it. So where several
        // fit, one of them may do so only for a failure, which was reported where it is, and none is the call's.
        if remaining.count > 1,
           remaining.contains(where: { $0.signature.hasFailed || $0.passesFailedMember(in: declarations) }) {
            return reachingFailed(settling: values)
        }

        // Several fit, each owning a `&` argument.
        if !takeWrittenReferences, remaining.count > 1 {
            reportMiswritten(values, among: remaining, named: name, labels: labels, in: range)
            return nil
        }

        // Where several fit and none of them is the call's, the arguments' literals are settled for their own errors.
        guard let chosen = chosen(among: remaining, named: name, in: range) else {
            expressions.reportSettlingErrors(of: values)
            return nil
        }

        // A parameter whose type isn't known was reported where it is declared, and takes any argument, so the
        // arguments report only their own errors, as they do where the call has one candidate.
        let expectations = expectations(of: chosen, named: name, among: fitting)
        guard expectations.count == values.count else {
            expressions.reportSettlingErrors(of: values)
            return nil
        }

        // The chosen candidate's parameters settle the untyped arguments, and take each argument as it fits them.
        let settled = zip(values, expectations).compactMap { expressions.settled($0, expecting: $1) }

        // An argument that failed to settle to its parameter's type was reported.
        guard settled.count == values.count else {
            return nil
        }
        return (chosen.signature, settled)
    }

    /// Gives no match for a call whose arguments have `values`, and that a declaration that failed leaves open, which
    /// was reported there. Reports only the values' own errors.
    private func reachingFailed(settling values: borrowing [CheckedValue]) -> Match? {
        // The call fails with no error of its own, so its body is marked as one that has failed.
        errors.taint()
        expressions.reportSettlingErrors(of: values)
        return nil
    }

    /// The candidate of `remaining`, none of which failed, that the call reaches. Reports a call that several fit,
    /// naming them as `name`.
    private func chosen(
        among remaining: borrowing [PairedCandidate],
        named name: borrowing String,
        in range: borrowing SourceLocation,
    ) -> PairedCandidate? {
        // A candidate that alone remains is the call's.
        if remaining.count == 1 {
            return remaining[0]
        }

        // Of several, the one that alone takes each untyped argument as its default type is the call's, so `f(1)`
        // takes an `Int` as `let x = 1` does.
        let defaulting = (copy remaining).filter(\.givesDefaultTypes)
        if defaulting.count == 1 {
            return defaulting[0]
        }

        // Of several still, the one declared nearest the call is the call's, so a struct's static function beats a
        // program's function in the struct's own bodies.
        let tied = defaulting.isEmpty ? copy remaining : defaulting
        let nearest = tied.map(\.signature.namespace.nearness).min()
        let nearestTied = tied.filter { $0.signature.namespace.nearness == nearest }
        if nearestTied.count == 1 {
            return nearestTied[0]
        }

        // Otherwise an argument that waits for a type fits more than one of the functions.
        errors.report(.ambiguousCall(name: copy name), at: copy range)
        return nil
    }

    /// What the parameter of `chosen` that takes each argument expects of it, where the call names the function as
    /// `name`. Each notes whether one of `fitting`, the candidates the arguments fit, borrows the argument. A parameter
    /// whose type isn't known expects nothing, and is left out.
    private func expectations(
        of chosen: borrowing PairedCandidate,
        named name: borrowing String,
        among fitting: borrowing [PairedCandidate],
    ) -> [Expectation] {
        chosen.pairs.indices.compactMap { index in
            let isBorrowedByOverload = fitting.contains { $0.pairs.parameter(at: index).convention == .borrowed }
            let parameter = chosen.pairs.parameter(at: index)
            return parameter.expectation(calledAs: name, isBorrowedByOverload: isBorrowedByOverload)
        }
    }

    /// Whether `arguments` fit the labels and the parameter types of any of `candidates`.
    private func fits(_ arguments: borrowing [CallArgument], anyOf candidates: borrowing [Signature]) -> Bool {
        // An argument that failed fits none.
        let values = arguments.compactMap(\.value)
        return values.count == arguments.count
            && !fitting(candidates, passing: arguments.map(\.label), values).isEmpty
    }

    /// The candidates whose labels a call passing `labels` and `values` matches, in order, and whose parameter types
    /// the values fit, each with the values beside its parameters.
    private func fitting(
        _ candidates: borrowing [Signature],
        passing labels: borrowing [String?],
        _ values: borrowing [CheckedValue],
    ) -> [PairedCandidate] {
        // Keep the candidates that the labels and the typed arguments fit, so that an untyped argument is offered only
        // the parameters of those they leave.
        var typedFit: [PairedCandidate] = []
        for index in candidates.indices {
            if let candidate = PairedCandidate(candidates[index], passing: labels, copy values),
               candidate.fitsTypes(in: declarations, where: { $0.type != nil }) {
                typedFit.append(candidate)
            }
        }

        // Each untyped argument takes each remaining candidate's parameter type, and a candidate it doesn't fit drops
        // out.
        return typedFit.filter { $0.fitsTypes(in: declarations, where: { $0.type == nil }) }
    }

    /// The ones of `fitting`, the candidates whose labels and types `values` fit, that the call can reach, and
    /// whether they take its `&` arguments.
    private func remaining(
        of fitting: borrowing [PairedCandidate],
        passing values: borrowing [CheckedValue],
    ) -> (candidates: [PairedCandidate], takeWrittenReferences: Bool) {
        // A candidate drops out where it borrows for change an argument written without `mutable`, or the other way
        // round; where all do, all stay, so the one reached reports how to write its arguments.
        let mutableLendsFit = (copy fitting).filter(\.takesMutableLends)
        let mutableFit = mutableLendsFit.isEmpty ? copy fitting : mutableLendsFit

        // A candidate that owns a `&` argument drops out; where all do, all stay, so the one reached reports how to
        // write it.
        let takingReferences = mutableFit.filter(\.takesReferences)
        guard !takingReferences.isEmpty else {
            return (mutableFit, false)
        }

        // A candidate that needs a conversion, a bare place lent or a value widened, drops out where another needs
        // none.
        let areReferences = countedAsReferences(values, by: takingReferences)
        let unconverted = takingReferences.filter { $0.takesUnconverted(areReferences: areReferences) }
        return (unconverted.isEmpty ? takingReferences : unconverted, true)
    }

    /// Whether each value counts as a shared reference when choosing among candidates. A value that every candidate
    /// takes the same way counts as they take it, since how they take it tells none apart.
    private func countedAsReferences(
        _ values: borrowing [CheckedValue],
        by candidates: borrowing [PairedCandidate],
    ) -> [Bool] {
        values.indices.map { index in
            // Where every candidate takes the value the same way, it counts as they take it.
            let conventions = Set(candidates.map { $0.pairs.parameter(at: index).convention })
            if conventions.count == 1 {
                return conventions.first == .borrowed
            }

            // Otherwise the value counts as what it is.
            return values[index].lendsPlace || holdsSharedReference(values[index])
        }
    }

    /// Whether `value` is a local that holds a shared reference, or an `if` or a block that ends in them.
    private func holdsSharedReference(_ value: borrowing CheckedValue) -> Bool {
        // A typed value is no local.
        guard case .waiting(let waiting) = copy value else {
            return false
        }

        // Look at the local itself, or at what the value ends in.
        return switch waiting {
        case .barePlace(let bare):
            namesSharedReference(bare.place)
        case .branched(let branched):
            endsInSharedReferences(branched)
        case .block(let block):
            holdsSharedReference(block.value)
        case .numberLiteral,
            .operation,
            .arrayLiteral,
            .implicitMember,
            .missingResult,
            .typeValue,
            .lentPlace,
            .mutablyLentPlace:
            false
        }
    }

    /// Whether `place` is a whole local that holds a shared reference.
    private func namesSharedReference(_ place: borrowing CheckedPlace) -> Bool {
        // A part of a local, or a place outside one, isn't a whole local.
        guard place.steps.isEmpty, let local = place.local else {
            return false
        }

        // The local's kind tells what it holds.
        return expressions.names[local].kind.holdsSharedReference
    }

    /// Whether every branch of `branched` that runs to its end ends in a shared reference.
    private func endsInSharedReferences(_ branched: borrowing BranchedValue) -> Bool {
        // Look only at the branches that run to their end, of which there must be one.
        let reached = branched.reachedEnds
        return !reached.isEmpty && reached.allSatisfy { $0.value.map(holdsSharedReference) ?? false }
    }

    /// Reports `values`, which several of `candidates` fit by type though each owns a `&` argument.
    private func reportMiswritten(
        _ values: borrowing [CheckedValue],
        among candidates: borrowing [PairedCandidate],
        named name: borrowing String,
        labels: borrowing [String?],
        in range: borrowing SourceLocation,
    ) {
        // Candidates that take the arguments in different ways can't tell how to write them.
        let conventions = candidates[0].pairs.map(\.parameter.convention)
        guard candidates.allSatisfy({ $0.pairs.map(\.parameter.convention) == conventions }) else {
            reportNoMatch(of: name, labels: labels, values: values, in: range)
            return
        }

        // The candidates differ only in types the arguments fit, so the first stands for them all. The call still
        // fails, so its body is tainted, whatever the arguments report.
        for (parameter, value) in candidates[0].pairs {
            if let expected = parameter.expectation(calledAs: name, isBorrowedByOverload: false) {
                _ = expressions.settled(value, expecting: expected)
            }
        }
        errors.taint()
    }

    /// Reports a call of `name` whose arguments, with `labels` and `values`, fit none of its functions, unless an
    /// untyped argument reports an error as it settles to its default type, which is reported in its place.
    private func reportNoMatch(
        of name: borrowing String,
        labels: borrowing [String?],
        values: borrowing [CheckedValue],
        in range: borrowing SourceLocation,
    ) {
        // Each untyped argument takes its default type, which the error names it by.
        let reportedBefore = errors.count
        let types = values.compactMap { spelledType(of: $0) }

        // An argument that reports an error as it settles, such as a literal its default type can't hold, is the
        // error in place of the mismatch. The call still fails, so its body is tainted.
        guard types.count == values.count, errors.count == reportedBefore else {
            errors.taint()
            return
        }

        // Report the mismatch with the arguments as the call writes them.
        let typed = values.indices.map {
            (label: labels[$0], type: types[$0], convention: writtenConvention(of: values[$0]))
        }
        errors.report(.noMatchingFunction(name: copy name, arguments: spelling(of: typed)), at: copy range)
    }

    /// The type an error naming the call's arguments spells `value` by, or nil where it fails to settle, which is
    /// reported. A `&` or a `mutable` takes its place's type, since no parameter settles it.
    private func spelledType(of value: borrowing CheckedValue) -> RayoType? {
        // Name a lent place by its own type.
        let lendsForChange = value.lendsForChange
        if value.lendsPlace || lendsForChange, let type = value.type {
            return type
        }

        // Settle any other value to its default type.
        return expressions.settled(copy value, toward: nil, at: .operand)?.type
    }

    /// The convention of a parameter that takes `value` as the source writes it: one that borrows for change for a
    /// `mutable`, one that borrows for a `&`, and one that owns for anything else.
    private func writtenConvention(of value: borrowing CheckedValue) -> ParameterConvention {
        if value.lendsForChange {
            .mutable
        } else if value.lendsPlace {
            .borrowed
        } else {
            .owned
        }
    }

    /// The values of `arguments`, or nil where one failed, which was reported. The others then settle on their own, for
    /// their own errors.
    private func values(of arguments: borrowing [CallArgument]) -> [CheckedValue]? {
        // Settle the values that are left where one failed.
        let values = arguments.compactMap(\.value)
        guard values.count == arguments.count else {
            reportErrors(of: arguments)
            return nil
        }

        // Every argument has its value.
        return values
    }

    /// Reports the errors that the values of `arguments` give as they settle, where no function's parameters take them.
    private func reportErrors(of arguments: borrowing [CallArgument]) {
        expressions.reportSettlingErrors(of: arguments.map(\.value))
    }

    /// The arguments as an error writes them.
    private func spelling(of arguments: borrowing [TypedArgument]) -> String {
        // Write each argument's label, its reference mark and its type.
        let written = arguments.map { argument in
            let label = argument.label.map { "\($0): " } ?? ""
            return label + argument.convention.reference + "\(expressions.typeName(of: argument.type))"
        }
        return written.joined(separator: ", ")
    }
}
