import RayoCheckedModule

/// A function's name, its parameters' labels, conventions and types, and its result type: everything a call is
/// checked against, apart from the function's body. Each function the module declares has one, and so does each
/// struct's primary initializer, each of the prelude's built-ins, and an array's `init(repeating:)`.
struct Signature: CustomStringConvertible {
    /// The name alone, such as `grunt` in `Enemy.grunt`.
    var ownName: String
    var target: CallTarget
    var parameters: [Parameter]
    var result: DeclaredResult
    /// Whether only `unsafe` code calls the function, as it is for a C function, whose code the compiler can't check.
    var isUnsafe = false
    /// Where the function's name is declared.
    var namespace = FunctionNamespace.module

    /// The function's own name, after the name of the type that declares it where one does, such as `Enemy.grunt`.
    var name: String {
        namespace.declaredOwner.qualifying(ownName)
    }

    /// The name and the parameters, such as `f(_: Int, by: Bool)`, which tell the function apart from every other.
    var description: String {
        FunctionDeclaration.name(name, parameters: parameters.map { (label: $0.label, type: $0.spelledType) })
    }

    /// The name and the parameters' labels, such as `memcpy(_:_:_:)`, as an error names what a call calls.
    var labeledName: String {
        let labels = parameters.map { "\($0.label ?? "_"):" }.joined()
        return "\(name)(\(labels))"
    }

    /// Whether the declaration failed: a parameter's type or the written result type isn't known, which was reported
    /// there.
    var hasFailed: Bool {
        !knowsParameterTypes || result.hasFailed
    }

    /// Whether the type of every parameter is known. One that isn't was reported in the declaration.
    var knowsParameterTypes: Bool {
        parameters.allSatisfy { $0.type != nil }
    }

    /// Whether the other signature takes arguments with the same labels and types, and takes each as its own
    /// parameter does, so no call could tell the two apart. A type that isn't known matches none, since its error was
    /// already reported where it is written.
    func takesArguments(like other: Signature) -> Bool {
        parameters.count == other.parameters.count && zip(parameters, other.parameters).allSatisfy { mine, theirs in
            mine.label == theirs.label && mine.convention == theirs.convention && mine.type != nil
                && mine.type == theirs.type
        }
    }

    /// Whether the signature, of a C function, and `other`'s give each parameter and the result the same C type,
    /// whatever their names. A type that isn't known matches any, and so does a reference, since C takes none and
    /// both were reported where they are written.
    func agreesOnCTypes(with other: Signature) -> Bool {
        let parametersMatch = parameters.count == other.parameters.count
            && zip(parameters, other.parameters).allSatisfy { mine, theirs in
                mine.type == nil || theirs.type == nil || mine.type == theirs.type
            }
        let resultsMatch = switch (result, other.result) {
        case (.type(let mine), .type(let theirs)):
            mine == theirs
        default:
            true
        }
        return parametersMatch && resultsMatch
    }

    /// Whether a borrowing parameter takes each argument written as a `&`, or with a branch written so.
    func takesReferences(in arguments: [CheckedValue]) -> Bool {
        parameters.count == arguments.count && zip(parameters, arguments).allSatisfy { parameter, argument in
            parameter.convention == .borrowed || !argument.mayLendPlace
        }
    }

    /// Whether each argument written as a `mutable` goes to a parameter that borrows its argument for change, and
    /// each other argument to one that doesn't.
    func takesMutableLends(in arguments: [CheckedValue]) -> Bool {
        parameters.count == arguments.count && zip(parameters, arguments).allSatisfy { parameter, argument in
            (parameter.convention == .mutable) == argument.lendsForChange
        }
    }

    /// Whether each argument goes to a parameter that takes it with no conversion: a reference, as `areReferences`
    /// counts it, to a borrowing one and any other value to an owning one, each typed value of the parameter's own
    /// type. A parameter whose type isn't known takes any type.
    func takesUnconverted(_ arguments: [CheckedValue], areReferences: [Bool]) -> Bool {
        let conventionsMatch = zip(parameters, areReferences).allSatisfy { parameter, isReference in
            (parameter.convention == .borrowed) == isReference
        }
        let typesMatch = zip(parameters, arguments).allSatisfy { parameter, argument in
            guard let type = argument.type, let parameterType = parameter.type else {
                return true
            }
            return type == parameterType
        }
        return parameters.count == arguments.count && conventionsMatch && typesMatch
    }

    /// Whether each argument that waits for a type goes to a parameter of the type it settles to where its position
    /// gives none, as a number's goes to an `Int`. A typed argument goes to any parameter.
    func givesDefaultTypes(to arguments: [CheckedValue]) -> Bool {
        parameters.count == arguments.count && zip(parameters, arguments).allSatisfy { parameter, argument in
            // A typed argument picks by its own type, and one with no default type, such as `.init(…)`, picks none.
            guard argument.type == nil, let defaultType = argument.typeOrDefault else {
                return argument.type != nil
            }
            return defaultType == parameter.type
        }
    }

    /// Whether the function is one of the prelude's built-ins.
    var isBuiltin: Bool {
        if case .callee(.builtin) = target {
            true
        } else {
            false
        }
    }

    /// Whether a call may pass arguments with these labels, in this order.
    func takesLabels(_ labels: [String?]) -> Bool {
        parameters.count == labels.count && zip(parameters, labels).allSatisfy {
            $0.label == $1
        }
    }

    /// Whether each argument the filter picks fits its parameter's type, taken in order, where `declarations`
    /// gives the members an implicit member names. A parameter whose type isn't known takes any argument, so a
    /// mistake in the declaration gives no further error at each call.
    func takes(
        _ arguments: [CheckedValue],
        in declarations: Declarations,
        where isConsidered: (CheckedValue) -> Bool,
    ) -> Bool {
        parameters.count == arguments.count && zip(parameters, arguments).allSatisfy { parameter, argument in
            guard isConsidered(argument), let type = parameter.type else {
                return true
            }
            return takes(argument, as: type, in: declarations)
        }
    }

    /// Whether one of `arguments` names a member of its parameter's type whose declaration failed, so nothing says
    /// whether the function takes it.
    func passesFailedMember(
        among arguments: borrowing [CheckedValue],
        in declarations: borrowing Declarations,
    ) -> Bool {
        zip(parameters, copy arguments).contains { parameter, argument in
            guard let type = parameter.type else {
                return false
            }
            return argument.namesFailedMember(in: type, among: declarations)
        }
    }

    /// Whether `argument` fits a parameter of `type`, where `declarations` gives the members an implicit member
    /// names.
    private func takes(_ argument: CheckedValue, as type: RayoType, in declarations: Declarations) -> Bool {
        // The prelude's built-ins of one name stand in for one generic function, which binds an argument that waits
        // for a type to its default type, whatever its value. So only that type's built-in takes it, and `UInt8(1)`
        // converts an Int.
        if isBuiltin, argument.type == nil, let defaultType = argument.typeOrDefault {
            return TypeFit.fits(defaultType, type)
        }
        return argument.fits(type, in: declarations)
    }
}

extension Signature {
    /// The signature of a built-in function, under the name a call writes to reach it. A borrowing built-in is lent
    /// bare temporaries, but for `ptr(to:)`, whose result is its argument's address.
    init(of builtin: Builtin) {
        // Refuse a bare temporary only where the result would outlive it.
        let lentTemporary: LentTemporary = if case .address = builtin {
            .refused
        } else {
            .lent
        }

        // Take the built-in's own parameters and result.
        let parameters = builtin.parameters.map {
            Parameter($0, of: .function, lentTemporary: lentTemporary)
        }
        self.init(
            ownName: builtin.name.spelling,
            target: .callee(.builtin(builtin)),
            parameters: parameters,
            result: .type(builtin.result),
        )
    }

    /// The signature of `method`, a built-in method called on `receiver`, as a call through the receiver writes it:
    /// with the parameters after the first, which takes the receiver.
    init(of method: Builtin, calledOn receiver: CheckedExpr) {
        let parameters = method.parameters.dropFirst().map { Parameter($0, of: .function, lentTemporary: .lent) }
        self.init(
            ownName: method.name.spelling,
            target: .method(method, receiver: receiver),
            parameters: parameters,
            result: .type(method.result),
        )
    }

    /// The signature of `init(repeating:)` of the array of `count` values of `element`, which makes the array with
    /// each element a copy of its one argument, which its parameter owns.
    init(fillingArrayOf count: UInt64, _ element: RayoType) {
        let parameter = Parameter(
            FunctionParameter(label: "repeating", convention: .owned, type: element),
            of: .repeatedElement,
            lentTemporary: .unsupported,
        )
        self.init(
            ownName: TypeMember.initializerName,
            target: .filledArray,
            parameters: [parameter],
            result: .type(.array(count: count, element: element)),
        )
    }
}
