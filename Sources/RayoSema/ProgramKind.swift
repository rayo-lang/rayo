/// Whether the source file must provide an entry point.
public enum ProgramKind: ~Copyable {
    /// Check all declarations even when the file has no `main`.
    case library
    /// Require a top-level `main` in the program's own file.
    case executable
}
