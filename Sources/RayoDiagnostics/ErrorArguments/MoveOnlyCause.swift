/// What makes a type move-only, as an error names it: `it's declared '~Copyable'`, or `'hand' holds a Ticket, which is
/// declared '~Copyable'`.
public struct MoveOnlyCause: Sendable, Hashable, CustomStringConvertible {
    /// The way from a value of the type to the part that can't be copied, which is empty where that is the value
    /// itself.
    public var path: PartPath
    /// The type of that part.
    public var type: TypeName

    public init(path: consuming PartPath, type: consuming TypeName) {
        self.path = path
        self.type = type
    }

    public var description: String {
        path.isEmpty ? "it's declared '~Copyable'" : "\(path) holds \(type.withArticle), which is declared '~Copyable'"
    }
}
