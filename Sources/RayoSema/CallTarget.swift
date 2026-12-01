import RayoCheckedProgram

/// What a call does once it has chosen the signature it reaches: call a function, or make an array.
enum CallTarget {
    /// A function the file declares, or a built-in, which the call calls with its arguments.
    case callee(Callee)
    /// An array's `init(repeating:)`, which makes the array with each element a copy of the call's one argument.
    case filledArray

    /// The checked call that passes `arguments`, each settled to its parameter's type, to the target, whose
    /// parameters are `parameters` and whose result is a value of `result`, among the file's `types`.
    func call(
        passing arguments: [CheckedExpr], to parameters: [Parameter], returning result: RayoType,
        among types: NamedTypes,
    ) -> CheckedExprKind {
        switch self {
        case .callee(let callee):
            let passed = zip(arguments, parameters).map { CheckedArgument(passing: $0, as: $1.convention) }
            let pointers = Self.pointers(of: callee, taking: parameters, returning: result, among: types)
            return .call(callee, arguments: passed, pointers: pointers)
        case .filledArray:
            return .filledArray(arguments[0])
        }
    }

    /// What `callee`, whose parameters are `parameters` and whose result is a value of `result`, may do through
    /// pointers. A function may change a place through a pointer that a parameter's type holds. It may keep the
    /// address of a place it is lent where a parameter's type or its result's holds a pointer, through which it could
    /// hand on the address `ptr(to:)` takes. `ptr(to:)` keeps the address it gives back, and no other built-in does
    /// either.
    private static func pointers(
        of callee: Callee, taking parameters: [Parameter], returning result: RayoType, among types: NamedTypes,
    ) -> CallPointers {
        switch callee {
        case .builtin(.address):
            return CallPointers(mayChangePointees: false, mayKeepLentAddresses: true)
        case .builtin:
            return .none
        case .function:
            let takesPointer = parameters.contains { $0.type.map(types.holdsPointer) ?? false }
            return CallPointers(mayChangePointees: takesPointer,
                                mayKeepLentAddresses: takesPointer || types.holdsPointer(result))
        }
    }
}
