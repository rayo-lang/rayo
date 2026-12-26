/// Identifies a struct or an enum of a program.
public struct StructID: Hashable, Sendable {
    /// The module that declares the type.
    public var module: ModuleName
    /// Where the type is in its program's `TypeTable`, which says what it is. No type of another module shares it.
    public var index: Int
    public var name: String

    public init(module: consuming ModuleName, index: consuming Int, name: consuming String) {
        self.module = module
        self.index = index
        self.name = name
    }
}
