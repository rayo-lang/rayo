/// What gives the `self` of an initializer its value, once on each path.
public enum SelfMaker: Sendable, Hashable {
    /// A `self.init(…)`, which calls another initializer of a struct.
    case delegation
    /// An assignment of a whole value to `self`, in an enum, which has no primary initializer to call.
    case assignment

    /// Why `self` doesn't exist where no path made it, as an error says it.
    var absence: String {
        switch self {
        case .delegation:
            "'self.init' hasn't run"
        case .assignment:
            "nothing has assigned it yet"
        }
    }

    /// Why `self` may not exist where some paths made it, as an error says it.
    var possibleAbsence: String {
        switch self {
        case .delegation:
            "'self.init' hasn't run on every path"
        case .assignment:
            "it isn't assigned on every path"
        }
    }

    /// What is wrong with making `self` where each path made it already, as an error says it.
    var repetition: String {
        switch self {
        case .delegation:
            "'self.init' has run already, and makes 'self' only once"
        case .assignment:
            "'self' is assigned already, and an 'init' assigns it only once"
        }
    }

    /// What is wrong with making `self` where some paths made it already, as an error says it.
    var possibleRepetition: String {
        switch self {
        case .delegation:
            "'self.init' may have run already, and makes 'self' only once"
        case .assignment:
            "'self' may be assigned already, and an 'init' assigns it only once"
        }
    }
}
