/// The name of a module, which qualifies each function the module declares, so two modules' functions of one name are
/// two functions: `main.f(_: Int)` and `std.f(_: Int)`.
public struct ModuleName: Hashable, Sendable, CustomStringConvertible {
    /// The default name for a module compiled without an explicit name.
    public static let main = ModuleName("main")
    /// The module of std's declarations, its prelude's among them.
    public static let std = ModuleName("std")

    public let description: String

    /// The module `name` names, which holds no dot, since a dot ends a module's name in a qualified name.
    public init(_ name: String) {
        precondition(!name.isEmpty && !name.contains("."), "a module's name is a word, with no dot")
        description = name
    }

    /// Marks static functions whose first argument label could be mistaken for a method's receiver.
    public func qualifying(_ name: borrowing String, staticFirstLabel: borrowing String? = nil) -> String {
        let prefix = staticFirstLabel == "self" ? "static " : ""
        return "\(prefix)\(description).\(name)"
    }
}
