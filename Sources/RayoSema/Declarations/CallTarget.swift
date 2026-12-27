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
        passing arguments: borrowing [CheckedExpr],
        to parameters: borrowing [Parameter],
        returning result: borrowing RayoType,
        among types: borrowing NamedTypes,
    ) -> CheckedExprKind {
        // Pass each argument as its parameter takes it.
        let passed = zip(copy arguments, copy parameters).map { CheckedArgument(passing: $0, as: $1.convention) }

        // Make the call of what the target is.
        switch self {
        // A parameter with no type was reported, and holds no pointer.
        case .callee(let callee):
            let pointers = types.pointers(of: callee, taking: parameters.compactMap(\.type), returning: result)
            return .call(callee, arguments: passed, pointers: pointers)
        case .method(let method, let receiver):
            let passedReceiver = CheckedArgument(passing: receiver, as: method.parameters[0].convention)
            return .call(.builtin(method), arguments: [passedReceiver] + passed, pointers: method.pointers)
        case .structMethod(let id, let receiver, let receiverType):
            let callee = Callee.function(id)
            let taken = [receiverType] + parameters.compactMap(\.type)
            let pointers = types.pointers(of: callee, taking: taken, returning: result)
            return .call(callee, arguments: [receiver] + passed, pointers: pointers)
        case .filledArray:
            return .filledArray(arguments[0])
        }
    }
}
