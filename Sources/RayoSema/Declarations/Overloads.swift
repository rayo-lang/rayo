import RayoCheckedModule

/// The functions of one name that a call in a module may reach. They are settled as the module's functions are
/// declared, since each call of the name reads them.
struct Overloads {
    /// The functions, the module's own first.
    private(set) var reachable: [Signature]
    /// How many of them are the module's own.
    private var ownCount = 0

    /// The functions that the prelude declares, before the module declares any of the name.
    init(ofPrelude functions: consuming [Signature]) {
        reachable = functions
    }

    /// Declares `signature` as one of the module's own, unless another of those takes arguments with its labels and
    /// parameter types, so no call could tell the two apart, and returns whether it did.
    mutating func declare(_ signature: borrowing Signature) -> Bool {
        // Look for one of the module's own that takes the same arguments.
        let signature = copy signature
        guard !reachable[..<ownCount].contains(where: { $0.takesArguments(like: signature) }) else {
            return false
        }

        // It shadows the prelude's that takes the same arguments, and overloads the rest.
        reachable.removeAll { $0.takesArguments(like: signature) }
        reachable.insert(signature, at: ownCount)
        ownCount += 1
        return true
    }
}
