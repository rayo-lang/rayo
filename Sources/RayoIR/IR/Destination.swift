import RayoSource

/// The place a statement stores its value in, and where the source names it.
public struct Destination: Equatable, Sendable {
    /// What a store needs the place to have been given before, on each path that reaches it.
    public enum Requirement: Sendable {
        /// Nothing: how the place's local is declared says whether it may take another value.
        case none
        /// No value yet, as where an initializer's `self` is made.
        case unassigned
        /// A value, as where another replaces the one that an initializer's `self` was made with.
        case assigned
    }

    public var place: Place
    public var range: SourceLocation
    public var requirement: Requirement

    public init(
        _ place: consuming Place,
        at range: consuming SourceLocation,
        requiring requirement: consuming Requirement = .none,
    ) {
        self.place = place
        self.range = range
        self.requirement = requirement
    }
}
