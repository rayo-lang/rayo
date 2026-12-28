import RayoDiagnostics

/// How code may copy the values of a type.
public enum Copyability: Sendable {
    /// A position copies a value from its place with no `copy` written.
    case implicit
    /// Code copies a value where it writes `copy`.
    case written
    /// No value is ever copied.
    case moveOnly
}

/// A part of a value that is move-only by its own type's declaration, which keeps the whole value from being copied.
public struct MoveOnlyPart: Equatable, Sendable {
    /// The way from the value to the part, which is empty where the part is the value itself.
    public var path: PartPath
    /// The type of the part.
    public var type: StructID
    /// What in the type's declaration makes it move-only.
    public var reason: MoveOnlyCause.Reason
}
