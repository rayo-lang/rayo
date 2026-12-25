import RayoSource

/// The place a statement stores its value in, and where the source names it.
public struct Destination: Equatable, Sendable {
    public var place: Place
    public var range: SourceLocation

    public init(_ place: consuming Place, at range: consuming SourceLocation) {
        self.place = place
        self.range = range
    }
}
