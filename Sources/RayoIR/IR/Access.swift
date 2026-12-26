import RayoSource

/// What an access does, to which place, and where the source names the place.
public struct Access: Equatable, Sendable {
    public var kind: AccessKind
    /// Whether the call the access is lent to may keep the place's address once it returns, as `ptr(to:)` does, so
    /// code may reach the place through a pointer at any point after. It is stored beside `kind`, in the word that
    /// already holds it, so an access, and each effect that begins one, takes no more memory for it.
    public var isAddressed: Bool
    public var place: Place
    public var range: SourceLocation

    public init(
        _ kind: consuming AccessKind,
        to place: consuming Place,
        at range: consuming SourceLocation,
        isAddressed: consuming Bool = false
    ) {
        self.kind = kind
        self.place = place
        self.range = range
        self.isAddressed = isAddressed
    }
}

/// What an access may do with the place it reaches, which decides the other accesses it conflicts with. Its raw
/// value is its name in the IR's text.
public enum AccessKind: String, Hashable, Sendable {
    /// Reads the place and changes nothing, as a borrowed argument does. Other reads may overlap it.
    case read
    /// May change the place, as a `mutable` argument does. No other access may overlap it.
    case modify
    /// Finds the place, whose address a temporary keeps for a later operation, and neither reads nor changes it. So it
    /// conflicts with no other access, and the place needs a value only where the later operation reaches it.
    case locate
}
