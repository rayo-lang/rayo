import RayoCheckedModule

/// The functions and cases that one type is declared with, by the names they are given.
struct DeclaredMembers {
    /// An enum's cases.
    private var cases: [String: CaseMember] = [:]
    /// The static functions, which a call reaches through the type.
    private var staticFunctions: [String: [Signature]] = [:]
    /// The methods, which a call reaches through a value of the type.
    private var methods: [String: [Signature]] = [:]
    /// The initializers written in Rayo, which the type has beside those that the compiler gives it.
    private var initializers: [Signature] = []
    /// The names of the members whose declarations failed.
    private var failed: Set<String> = []

    /// Declares `enumCase`, whose name no other case has.
    mutating func declare(_ enumCase: consuming CaseMember) {
        cases[enumCase.declared.name] = enumCase
    }

    /// Declares `signature` as the static function `name`, and returns nil, unless a case or a static function of the
    /// name declared already takes arguments with its labels and parameter types, which it returns. Where one is there,
    /// the calls that fit the two report nothing more, and neither does any other use of the name.
    mutating func declareStatic(_ signature: consuming Signature, named name: borrowing String) -> Signature? {
        // Find one that no call could tell apart from this one, a case among them.
        let others = staticFunctions[copy name, default: []]
        let taken = [cases[copy name]?.signature].compactMap(\.self) + others
        if let clash = taken.first(where: { [signature] in $0.takesArguments(like: signature) }) {
            cases[copy name]?.signature.contest(with: signature)
            for index in others.indices {
                staticFunctions[copy name]?[index].contest(with: signature)
            }
            declareFailed(named: copy name)
            return clash
        }

        // Add this one after the others of its name.
        staticFunctions[copy name] = others + [signature]
        return nil
    }

    /// Declares `signature` as the method `name`, and returns nil, unless a method declared already takes arguments
    /// with its labels and parameter types, which it returns, and which it isn't declared beside, whether or not the
    /// two take `self` alike. Where one is there, the calls that fit the two report nothing more, and neither does any
    /// other use of the name.
    mutating func declareMethod(_ signature: consuming Signature, named name: borrowing String) -> Signature? {
        // Find a method that no call could tell apart from this one.
        let others = methods[copy name, default: []]
        if let clash = others.first(where: { [signature] in $0.takesArguments(like: signature) }) {
            for index in others.indices {
                methods[copy name]?[index].contest(with: signature)
            }
            declareFailed(named: copy name)
            return clash
        }

        // Add this one after the others of its name.
        methods[copy name] = others + [signature]
        return nil
    }

    /// Declares `signature` as an initializer of the type, unless one of `given`, those that the compiler gives the
    /// type, or another declared already takes arguments with its labels and parameter types, which it returns. A call
    /// that fits the two gives a value of the type, whichever it means.
    mutating func declareInitializer(
        _ signature: consuming Signature,
        beside given: consuming [Signature],
    ) -> Signature? {
        // Find an initializer that no call could tell apart from this one.
        let others = given + initializers
        if let clash = others.first(where: { [signature] in $0.takesArguments(like: signature) }) {
            declareFailed(named: TypeMember.initializerName)
            return clash
        }

        // Add this one after the others.
        initializers.append(signature)
        return nil
    }

    /// Declares `name` as the name of a member whose declaration failed.
    mutating func declareFailed(named name: consuming String) {
        failed.insert(name)
    }

    /// These members with each function's signature as `resolve` gives it. One that it gives nil for failed, so its
    /// name is that of a declaration that failed.
    func resolved(by resolve: borrowing (Signature) -> Signature?) -> DeclaredMembers {
        // The declaration of a case gives its type, so only the functions wait for theirs.
        var resolved = self
        resolved.staticFunctions = staticFunctions.mapValues { $0.compactMap { resolve($0) } }
        resolved.methods = methods.mapValues { $0.compactMap { resolve($0) } }
        resolved.initializers = initializers.compactMap { resolve($0) }

        // A function that failed might have been the one a use of its name means.
        for (name, signatures) in staticFunctions where resolved.staticFunctions[name]?.count != signatures.count {
            resolved.declareFailed(named: name)
        }
        for (name, signatures) in methods where resolved.methods[name]?.count != signatures.count {
            resolved.declareFailed(named: name)
        }
        if resolved.initializers.count != initializers.count {
            resolved.declareFailed(named: TypeMember.initializerName)
        }
        return resolved
    }

    /// Whether the declaration of a member called `name` failed, whatever else has the name.
    func hasFailed(named name: borrowing String) -> Bool {
        failed.contains(copy name)
    }

    /// What `use` finds of the type's initializers, after `given`, those that the compiler gives the type, or nil where
    /// there is none.
    func initializers(beside given: consuming [Signature], for use: borrowing NameUse) -> TypeMember? {
        let all = given + initializers
        let found = all.isEmpty ? nil : TypeMember.initializers(all)
        return findsFailed(TypeMember.initializerName, for: use, whereDeclared: found != nil) ? .failed : found
    }

    /// What `use` finds of the methods called `name`, or nil where there is none.
    func methods(named name: borrowing String, for use: borrowing NameUse) -> InstanceMember? {
        let found = methods[copy name].map(InstanceMember.methods)
        return findsFailed(name, for: use, whereDeclared: found != nil) ? .failed : found
    }

    /// What `use` finds of the case and the static functions called `name`, or nil where there is none.
    func statics(named name: borrowing String, for use: borrowing NameUse) -> TypeMember? {
        // Give the case and the functions together.
        let enumCase = cases[copy name]
        let functions = staticFunctions[copy name, default: []]
        let found = enumCase == nil && functions.isEmpty
            ? nil
            : TypeMember.statics(StaticMembers(enumCase: enumCase, functions: functions))
        return findsFailed(name, for: use, whereDeclared: found != nil) ? .failed : found
    }

    /// Whether `use` finds the declaration of `name` that failed, where there is one. It might have been the one the
    /// use means, even where the name `isDeclared` too. A call tells by its arguments whether it means one of those
    /// declared, so it finds them first.
    private func findsFailed(
        _ name: borrowing String,
        for use: borrowing NameUse,
        whereDeclared isDeclared: borrowing Bool,
    ) -> Bool {
        // Only a name that failed has such a declaration.
        guard hasFailed(named: name) else {
            return false
        }

        // Tell whether the use prefers it to those declared.
        return switch copy use {
        case .call:
            !isDeclared
        case .ordinary:
            true
        }
    }
}

private extension Signature {
    /// Leaves a call of the function without a known result where no call could tell it apart from `other`, a later
    /// declaration of its name, which the call may mean as well.
    mutating func contest(with other: borrowing Signature) {
        if takesArguments(like: copy other) {
            result = .failed
        }
    }
}
