import RayoCheckedProgram

/// What a call does once it has chosen the signature it reaches: call a function, or make an array.
enum CallTarget {
    /// A function the file declares, or a built-in, which the call calls with its arguments.
    case callee(Callee)
    /// A built-in method of the receiver's type, which the call calls with the receiver before its arguments.
    case method(Builtin, receiver: CheckedExpr)
    /// An array's `init(repeating:)`, which makes the array with each element a copy of the call's one argument.
    case filledArray

    /// The checked call that passes `arguments`, each settled to its parameter's type, to the target, whose
    /// parameters are `parameters` and whose result is a value of `result`, among the file's `types`.
    func call(
        passing arguments: [CheckedExpr], to parameters: [Parameter], returning result: RayoType,
        among types: NamedTypes,
    ) -> CheckedExprKind {
        let passed = zip(arguments, parameters).map { CheckedArgument(passing: $0, as: $1.convention) }
        switch self {
        case .callee(let callee):
            let pointers = Self.pointers(of: callee, taking: parameters, returning: result, among: types)
            return .call(callee, arguments: passed, pointers: pointers)
        case .method(let method, let receiver):
            let passedReceiver = CheckedArgument(passing: receiver, as: method.parameters[0].convention)
            let pointers = Self.pointers(of: .builtin(method), taking: parameters, returning: result, among: types)
            return .call(.builtin(method), arguments: [passedReceiver] + passed, pointers: pointers)
        case .filledArray:
            return .filledArray(arguments[0])
        }
    }

    /// What `callee`, whose parameters are `parameters` and whose result is a value of `result`, may do through
    /// pointers.
    private static func pointers(
        of callee: Callee, taking parameters: [Parameter], returning result: RayoType, among types: NamedTypes,
    ) -> CallPointers {
        switch callee {
        case .builtin(let builtin):
            builtin.pointers
        // A parameter whose type isn't known was reported, and holds no pointer.
        case .function:
            types.pointers(ofFunctionTaking: parameters.compactMap(\.type), returning: result)
        }
    }
}
