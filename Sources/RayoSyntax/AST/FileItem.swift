/// An item at a file's top level: a declaration, or a `static if` whose branches hold items in turn.
public enum FileItem: Sendable {
    case declaration(Declaration)
    case staticIf(StaticIf<[FileItem]>)
}
