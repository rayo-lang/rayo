import RayoDiagnostics

/// An error that a position reports at a place the source writes there bare.
public struct PlaceError: Equatable {
    public var code: ErrorCode
    /// Whether the body keeps its meaning all the same, so the later stages still compile it.
    public var keepsMeaning: Bool

    public init(_ code: consuming ErrorCode, keepsMeaning: consuming Bool = false) {
        self.code = code
        self.keepsMeaning = keepsMeaning
    }
}
