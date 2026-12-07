/// The name of a module, which qualifies each function the module declares, so two modules' functions of one name are
/// two functions: `main.f(_: Int)` and `std.f(_: Int)`.
public struct ModuleName: Hashable, Sendable, CustomStringConvertible {
    /// The module of a program's own declarations.
    public static let program = ModuleName("main")
    /// The module of std's declarations, its prelude's among them.
    public static let std = ModuleName("std")

    public let description: String

    /// The module `name` names, which holds no dot, since a dot ends a module's name in a qualified name.
    package init(_ name: String) {
        precondition(!name.isEmpty && !name.contains("."), "a module's name is a word, with no dot")
        description = name
    }

    /// `name`, which the module declares, qualified by the module, such as `main.f(_: Int)`.
    public func qualifying(_ name: String) -> String {
        "\(description).\(name)"
    }

    /// The module and the name that `qualified` writes, such as `main` and `f(_: Int)` of `main.f(_: Int)`, or nil
    /// where no module qualifies it. The module's name ends at the first dot, since it holds none.
    package static func split(_ qualified: String) -> (module: ModuleName, name: String)? {
        guard let dot = qualified.firstIndex(of: "."), dot != qualified.startIndex else { return nil }
        let name = String(qualified[qualified.index(after: dot)...])
        return (ModuleName(String(qualified[..<dot])), name)
    }
}
