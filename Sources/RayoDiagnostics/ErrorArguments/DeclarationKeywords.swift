/// The keywords that begin a declaration, as an error lists them: `'func', 'struct', 'enum', 'extension' or 'extern'`.
public enum DeclarationKeywords: Sendable, Hashable, CustomStringConvertible {
    /// Those at a file's top level, which alone may hold an `extension`.
    case inFile
    /// Those in a type's body, which may hold an `init` or a `deinit`, as an extension's may.
    case inType
    /// Those in an extension's body, where a `case` has an error of its own.
    case inExtension

    public var description: String {
        switch self {
        case .inFile:
            "'func', 'struct', 'enum', 'extension' or 'extern'"
        case .inType,
            .inExtension:
            "'func', 'init', 'deinit', 'struct', 'enum' or 'extern'"
        }
    }
}
