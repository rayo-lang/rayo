import RayoCheckedModule
import RayoDiagnostics

/// A place that the source writes bare in a position, as the position needs it to decide what it does with the place:
/// what it holds, where it lies, and how an error names it.
struct GivenPlace {
    /// Whether the place's value is copied with no `copy` written.
    var isImplicitlyCopyable: Bool
    /// Whether the place holds an enum, which a match takes apart.
    var holdsEnum: Bool
    /// Where the place lies, which decides whether code may move the value out of it.
    var source: MoveSource
    /// The place as the source writes it, such as `boss` or `e.stats`, for an error that names it.
    var spelling: () -> String
    /// The place's type as an error names it.
    var typeName: () -> TypeName
}
