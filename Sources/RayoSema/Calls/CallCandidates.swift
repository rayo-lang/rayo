/// The functions that a call by a name chooses among.
struct CallCandidates {
    var functions: [Signature]
    /// Whether an enum's case without a payload has the name too. The case is a value, which no call reaches.
    var shareNameWithEmptyCase: Bool
    /// Whether a member of the name that failed, of a type that isn't known, may be missing here. A call that fits none
    /// of the functions may mean that one.
    var mayLackFailedMember = false

    init(_ functions: consuming [Signature], sharingNameWithEmptyCase shareNameWithEmptyCase: Bool = false) {
        self.functions = functions
        self.shareNameWithEmptyCase = shareNameWithEmptyCase
    }

    /// Whether a call that passes `count` arguments means the case without a payload: nothing else has the name, or the
    /// call passes nothing and no function takes nothing.
    func meanEmptyCase(passing count: borrowing Int) -> Bool {
        guard shareNameWithEmptyCase else {
            return false
        }
        if functions.isEmpty {
            return true
        }
        return copy count == 0 && !functions.contains { $0.parameters.isEmpty }
    }
}
