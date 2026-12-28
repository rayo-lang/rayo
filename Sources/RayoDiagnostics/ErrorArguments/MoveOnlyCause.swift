/// What makes a type move-only, as an error names it: `it's declared '~Copyable'`, or `'hand' holds a Ticket, which is
/// declared '~Copyable'`.
public struct MoveOnlyCause: Sendable, Hashable, CustomStringConvertible {
    /// What in a type's own declaration keeps its values from being copied.
    public enum Reason: Sendable, Hashable {
        /// The type lists `~Copyable`.
        case optsOut
        /// The type declares a `deinit`, which would run once for each copy.
        case declaresDeinit
    }

    /// The way from a value of the type to the part that can't be copied, which is empty where that is the value
    /// itself.
    public var path: PartPath
    /// The type of that part.
    public var type: TypeName
    /// What keeps the values of that type from being copied.
    public var reason: Reason

    public init(path: consuming PartPath, type: consuming TypeName, reason: consuming Reason) {
        self.path = path
        self.type = type
        self.reason = reason
    }

    public var description: String {
        // The type itself, or the part that holds the one to blame, comes before what that type declares.
        switch reason {
        case .optsOut:
            path.isEmpty ? "it's declared '~Copyable'" : "\(holder) is declared '~Copyable'"
        case .declaresDeinit:
            path.isEmpty ? "it declares a 'deinit'" : "\(holder) declares a 'deinit'"
        }
    }

    /// The part that holds the type to blame, as the subject of what the type declares: `'hand' holds a Ticket, which`.
    private var holder: String { "\(path) holds \(type.withArticle), which" }
}
