import RayoCheckedModule

/// What checking a function's body gave.
struct BodyCheck {
    /// The function's result type, nil where it isn't known.
    var result: RayoType?
    /// The body, nil for a function without one.
    var body: CheckedBody?
}
