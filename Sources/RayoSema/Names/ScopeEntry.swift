import RayoCheckedModule

/// What a name that a block or a function's parameter list declares stands for.
enum ScopeEntry {
    case local(LocalID)
    /// A name whose error was reported already, so its uses report nothing more. It holds the name where a declaration
    /// of it failed, and leaves it free for a local where nothing declares it.
    case failed(holdsName: Bool)
}
