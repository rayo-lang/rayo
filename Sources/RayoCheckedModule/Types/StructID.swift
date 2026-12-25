/// Identifies a struct or an enum of a program.
public struct StructID: Hashable, Sendable {
    /// Where the type is in its program's `TypeTable`, which says what it is.
    public var index: Int
    public var name: String

    public init(index: consuming Int, name: consuming String) {
        self.index = index
        self.name = name
    }
}
