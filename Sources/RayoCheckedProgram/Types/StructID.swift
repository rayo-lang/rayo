/// Identifies a named aggregate and records whether its cases carry data.
public struct StructID: Hashable, Sendable {
    /// Where the struct is in its program's `TypeTable`.
    public var index: Int
    public var name: String

    public enum Kind: Hashable, Sendable {
        case structure
        case enumeration(hasPayload: Bool)
    }

    public let kind: Kind

    public init(index: Int, name: String, kind: Kind = .structure) {
        self.kind = kind
        self.index = index
        self.name = name
    }
}
