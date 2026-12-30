/// The keywords that begin a declaration, as an error lists them: `'func', 'struct', 'enum', 'extension' or 'extern'`.
public enum DeclarationKeywords: Sendable, Hashable, CustomStringConvertible {
    /// Those at a file's top level, which alone may hold an `extension`.
    case inFile
    /// Those in the body of a type or an extension. Only these bodies may hold an `init` or a `deinit`.
    case inType

    public var description: String {
        switch self {
        case .inFile:
            "'func', 'struct', 'enum', 'extension' or 'extern'"
        case .inType:
            "'func', 'init', 'deinit', 'struct', 'enum' or 'extern'"
        }
    }
}
