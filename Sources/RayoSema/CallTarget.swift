import RayoCheckedProgram

/// What a call does once it has chosen the signature it reaches: call a function, or make an array.
enum CallTarget {
    /// A function the file declares, or a built-in, which the call calls with its arguments.
    case callee(Callee)
    /// An array's `init(repeating:)`, which makes the array with each element a copy of the call's one argument.
    case filledArray

    /// The checked call that passes `arguments`, each settled to its parameter's type, to the target, whose
    /// parameters are `parameters`, among the file's `types`.
    func call(
        passing arguments: [CheckedExpr], to parameters: [Parameter], among types: NamedTypes,
    ) -> CheckedExprKind {
        switch self {
        case .callee(let callee):
            let passed = zip(arguments, parameters).map { CheckedArgument(passing: $0, as: $1.convention) }
            return .call(callee, arguments: passed,
                         mayChangePointees: Self.mayChangePointees(callee, taking: parameters, among: types))
        case .filledArray:
            return .filledArray(arguments[0])
        }
    }

    /// Whether `callee`, whose parameters are `parameters`, may change a place through a pointer that an argument
    /// holds: a function may where a parameter's type holds one. A built-in changes nothing so: `ptr(to:)` gives back
    /// an address without following it.
    private static func mayChangePointees(
        _ callee: Callee, taking parameters: [Parameter], among types: NamedTypes,
    ) -> Bool {
        guard case .function = callee else { return false }
        return parameters.contains { $0.type.map(types.holdsPointer) ?? false }
    }
}
