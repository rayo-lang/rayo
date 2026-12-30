import RayoCheckedModule

/// What a call does once it has chosen the signature it reaches: call a function, or make an array.
enum CallTarget {
    /// A function the module declares, or a built-in, which the call calls with its arguments.
    case callee(Callee)
    /// A built-in method of the receiver's type, which the call calls with the receiver before its arguments.
    case method(Builtin, receiver: CheckedExpr)
    /// A method written in Rayo, which the call calls with the receiver, passed as the method takes `self`, before its
    /// arguments.
    case writtenMethod(FunctionID, receiver: CheckedArgument)
    /// An array's `init(repeating:)`, which makes the array with each element a copy of the call's one argument.
    case filledArray

    /// The checked call that passes `arguments`, each settled to its parameter's type, to the target, whose
    /// parameters are those of `signature`.
    func call(
        passing arguments: consuming [CheckedExpr],
        to signature: borrowing Signature,
    ) -> CheckedExprKind {
        // Pass each argument as its parameter takes it.
        guard let pairs = signature.pairing(copy arguments) else {
            preconditionFailure("a checked call passes one argument for each parameter")
        }
        let passed = pairs.map { CheckedArgument(passing: $0.argument, as: $0.parameter.convention) }

        // Make the call that the target stands for.
        return switch self {
        case .callee(let callee):
            .call(callee, arguments: passed)
        case .method(let method, let receiver):
            .call(
                .builtin(method),
                arguments: [CheckedArgument(passing: receiver, as: method.parameters[0].convention)] + passed,
            )
        case .writtenMethod(let id, let receiver):
            .call(.function(id), arguments: [receiver] + passed)
        case .filledArray:
            .filledArray(arguments[0])
        }
    }
}
