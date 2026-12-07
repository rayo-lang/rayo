/// std, the library of Rayo source that ships inside `rayoc`, which embeds it, so a program compiles with no file of
/// std on disk.
public enum Std {
    /// The source of std's prelude, whose declarations every program sees without an import.
    public static let prelude: [UInt8] = PackageResources.prelude_rayo
    /// The path that an error or a panic in std's prelude names it by, as a program's names the program's file.
    public static let preludePath = "std/prelude.rayo"
}
