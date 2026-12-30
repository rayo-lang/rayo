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

    /// What a `return` in the function's body gives. One in an initializer gives nothing, since it returns the `self`
    /// that the body makes.
    var returned: DeclaredResult {
        if case .initializers = namespace {
            .type(.void)
        } else {
            result
        }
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

    /// Whether the function is one of the prelude's built-ins.
    var isBuiltin: Bool {
        if case .callee(.builtin) = target {
            true
        } else {
            false
        }
    }

    /// `arguments`, which a call passes in order, each beside the parameter that takes it, or nil where the call passes
    /// too few or too many.
    func pairing<Argument>(_ arguments: consuming [Argument]) -> ArgumentPairs<Argument>? {
        ArgumentPairs(arguments, with: parameters)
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
