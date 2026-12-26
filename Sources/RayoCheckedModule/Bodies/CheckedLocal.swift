import RayoSource

/// A local of a checked body, one of its function's parameters, or a hidden local that holds a statement's subject.
public struct CheckedLocal: Sendable {
    /// The name the source declares the local with, or nil for a hidden local.
    public var name: String?
    public var type: RayoType
    public var kind: LocalKind
    /// Where the source declares the local's name, or writes the subject that a hidden local holds.
    public var range: SourceLocation

    public init(name: String?, type: RayoType, kind: LocalKind, range: SourceLocation) {
        self.name = name
        self.type = type
        self.kind = kind
        self.range = range
    }
}
