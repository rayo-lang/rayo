/// Reads source files and writes object files as raw bytes.
public protocol FileSystem: ~Copyable {
    /// Returns the entire file, or `nil` if the file could not be read.
    mutating func read(_ path: borrowing String) -> [UInt8]?

    /// Creates or replaces the file. Returns `false` if writing or closing it fails.
    mutating func write(_ bytes: borrowing [UInt8], to path: borrowing String) -> Bool

    /// Whether both paths lead to one existing file, however each is spelled and through any links.
    mutating func isSameFile(_ path: borrowing String, as other: borrowing String) -> Bool
}
