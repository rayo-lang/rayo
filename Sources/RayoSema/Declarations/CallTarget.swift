import RayoCheckedModule

/// What a call does once it has chosen the signature it reaches: call a function, or make an array.
enum CallTarget {
    /// A function the module declares, or a built-in, which the call calls with its arguments.
    case callee(Callee)
    /// A built-in method of the receiver's type, which the call calls with the receiver before its arguments.
    case method(Builtin, receiver: CheckedExpr)
    /// A struct's method, which the call calls with the receiver, passed as the method takes `self`, before its
    /// arguments.
    case structMethod(FunctionID, receiver: CheckedArgument, receiverType: RayoType)
    /// An array's `init(repeating:)`, which makes the array with each element a copy of the call's one argument.
    case filledArray

    /// The checked call that passes `arguments`, each settled to its parameter's type, to the target, whose
    /// parameters are `parameters` and whose result is a value of `result`, among the module's `types`.
    func call(
        passing arguments: consuming [CheckedExpr],
        to parameters: borrowing [Parameter],
        returning result: borrowing RayoType,
        among types: borrowing NamedTypes,
    ) -> CheckedExprKind {
        // Pass each argument as its parameter takes it. A parameter with no type was reported, and holds no pointer.
        let passed = zip(arguments, copy parameters).map { CheckedArgument(passing: $0, as: $1.convention) }
        let taken = parameters.compactMap(\.type)

        // Make the call that the target stands for.
        return switch self {
        case .callee(let callee):
            Self.call(callee, passing: passed, of: taken, returning: result, among: types)
        case .method(let method, let receiver):
            .call(
                .builtin(method),
                arguments: [CheckedArgument(passing: receiver, as: method.parameters[0].convention)] + passed,
                pointers: method.pointers,
            )
        case .structMethod(let id, let receiver, let receiverType):
            Self.call(
                .function(id),
                passing: [receiver] + passed,
                of: [receiverType] + taken,
                returning: result,
                among: types,
            )
        case .filledArray:
            .filledArray(arguments[0])
        }
    }

    /// The call of `callee` that passes `arguments`, whose types are `argumentTypes`, and gives a value of `result`,
    /// with what it may do through pointers.
    private static func call(
        _ callee: borrowing Callee,
        passing arguments: consuming [CheckedArgument],
        of argumentTypes: borrowing [RayoType],
        returning result: borrowing RayoType,
        among types: borrowing NamedTypes,
    ) -> CheckedExprKind {
        let pointers = types.pointers(of: callee, taking: argumentTypes, returning: result)
        return .call(copy callee, arguments: arguments, pointers: pointers)
    }
}
