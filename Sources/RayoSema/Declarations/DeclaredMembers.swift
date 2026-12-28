import RayoCheckedModule

/// The functions and cases that the body of one struct or enum declares, by the names it gives them.
struct DeclaredMembers {
    /// An enum's cases.
    private var cases: [String: CaseMember] = [:]
    /// The static functions, which a call reaches through the type.
    private var staticFunctions: [String: [Signature]] = [:]
    /// The methods, which a call reaches through a value of the type.
    private var methods: [String: [Signature]] = [:]
    /// The names of the members whose declarations failed.
    private var failed: Set<String> = []

    /// Declares `enumCase`, whose name no other case has.
    mutating func declare(_ enumCase: consuming CaseMember) {
        cases[enumCase.declared.name] = enumCase
    }

    /// Declares `signature` as the static function `name`, unless a call couldn't tell it apart from a case or
    /// another static function of the name, and returns whether it did. Where one is there, the uses of the name report
    /// nothing more.
    mutating func declareStatic(_ signature: consuming Signature, named name: borrowing String) -> Bool {
        // Look for one that takes the same arguments, a case among them.
        let others = staticFunctions[copy name, default: []]
        let taken = [cases[copy name]?.signature].compactMap(\.self) + others
        guard !taken.contains(where: { [signature] in $0.takesArguments(like: signature) }) else {
            declareFailed(named: copy name)
            return false
        }

        // Add it after the others of its name.
        staticFunctions[copy name] = others + [signature]
        return true
    }

    /// Declares `signature` as the method `name`, and returns nil, unless a method declared already takes arguments
    /// with its labels and parameter types, which it returns, and which it isn't declared beside, whether or not the
    /// two take `self` alike. Where one is there, the uses of the name report nothing more.
    mutating func declareMethod(_ signature: consuming Signature, named name: borrowing String) -> Signature? {
        // Find a method that no call could tell apart from this one.
        let others = methods[copy name, default: []]
        if let clash = others.first(where: { [signature] in $0.takesArguments(like: signature) }) {
            declareFailed(named: copy name)
            return clash
        }

        // Add this one after the others of its name.
        methods[copy name] = others + [signature]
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

        // A function that failed might have been the one a use of its name means.
        for (name, signatures) in staticFunctions where resolved.staticFunctions[name]?.count != signatures.count {
            resolved.declareFailed(named: name)
        }
        for (name, signatures) in methods where resolved.methods[name]?.count != signatures.count {
            resolved.declareFailed(named: name)
        }
        return resolved
    }

    /// The methods called `name`, or a declaration of the name that failed.
    func methods(named name: borrowing String) -> InstanceMember? {
        if failed.contains(copy name) {
            return .failed
        }
        return methods[copy name].map { .methods($0) }
    }

    /// The case and the static functions called `name`, or a declaration of the name that failed.
    func statics(named name: borrowing String) -> TypeMember? {
        // A declaration that failed might have been the one a use means, whatever else has the name.
        if failed.contains(copy name) {
            return .failed
        }

        // Give the case and the functions together.
        let enumCase = cases[copy name]
        let functions = staticFunctions[copy name, default: []]
        guard enumCase != nil || !functions.isEmpty else {
            return nil
        }
        return .statics(StaticMembers(enumCase: enumCase, functions: functions))
    }
}
