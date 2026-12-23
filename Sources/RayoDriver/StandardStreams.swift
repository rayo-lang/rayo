import Foundation

/// The files that a command reads and writes in place of standard input, output and error. The processes that it runs
/// get the same files, except clang and the tools that find a linker, whose output `rayo` reads itself.
public struct StandardStreams: Sendable {
    /// Each file, or nil for `rayo`'s own stream.
    var input: FileHandle?
    var output: FileHandle?
    var error: FileHandle?

    /// `rayo`'s own streams, except where a file is given.
    public init(
        input: consuming FileHandle? = nil,
        output: consuming FileHandle? = nil,
        error: consuming FileHandle? = nil,
    ) {
        self.input = input
        self.output = output
        self.error = error
    }

    /// Writes `text` to standard output.
    func writeOutput(_ text: borrowing String) {
        Self.write(text, to: output ?? .standardOutput)
    }

    /// Writes `text` to standard error.
    func writeError(_ text: borrowing String) {
        Self.write(text, to: error ?? .standardError)
    }

    /// Writes `text` to `file`. What can't be written has nowhere else to go, so a failed write leaves only the exit
    /// code.
    private static func write(_ text: borrowing String, to file: borrowing FileHandle) {
        try? file.write(contentsOf: Data(text.utf8))
    }
}
