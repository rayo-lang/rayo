/// A function's name qualified by the module that declares it, as the program's text writes it: `main.f(_: Int)`.
package struct QualifiedName: Equatable, Sendable {
    /// The module that declares the function, such as `main`.
    package var module: ModuleName
    /// The function's name within its module, such as `f(_: Int)`.
    package var name: String

    /// The module and the name that `qualified` writes, or nil where no module qualifies it. The module's name ends at
    /// the first dot, since it holds none.
    package init?(_ qualified: String) {
        guard let dot = qualified.firstIndex(of: "."), dot != qualified.startIndex else { return nil }
        module = ModuleName(String(qualified[..<dot]))
        name = String(qualified[qualified.index(after: dot)...])
    }
}
