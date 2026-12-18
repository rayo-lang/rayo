/// Identifies a named aggregate and records whether its cases carry data.
public struct StructID: Hashable, Sendable {
    /// Where the struct is in its program's `TypeTable`.
    public var index: Int
    public var name: String

    /// The declaration kind determines whether the value copies implicitly.
    public enum Kind: Hashable, Sendable {
        case structure
        case enumeration(hasPayload: Bool)
    }

    public let kind: Kind

    public init(index: consuming Int, name: consuming String, kind: consuming Kind = .structure) {
        self.kind = consume kind
        self.index = consume index
        self.name = consume name
    }
}
