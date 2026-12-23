import Foundation

/// What a run of a tool gives: its exit code, and what it and the processes it ran wrote to its standard output and
/// error.
struct CommandResult: Equatable, Sendable {
    var exitCode: Int32
    var output: String
    var errors: String
}

/// The files that a run writes its standard output and error to. Each stream has one of its own, so that neither fills
/// up and stalls the run while the other is read.
struct OutputFiles {
    private let outputFile: URL
    private let errorFile: URL

    let output: FileHandle
    let errors: FileHandle

    /// Makes the files in `directory`, and opens them.
    init(in directory: borrowing URL) throws {
        // Make each file.
        outputFile = try emptyFile(for: "stdout", in: directory)
        errorFile = try emptyFile(for: "stderr", in: directory)

        // Open each for the run to write to.
        output = try FileHandle(forWritingTo: outputFile)
        errors = try FileHandle(forWritingTo: errorFile)
    }

    /// Closes the files, and gives what a run that ended with `exitCode` wrote to them.
    func result(exitCode: borrowing Int32) throws -> CommandResult {
        // The files are read once this process holds them open no longer.
        try output.close()
        try errors.close()

        // Read each.
        return CommandResult(
            exitCode: copy exitCode,
            output: try String(contentsOf: outputFile, encoding: .utf8),
            errors: try String(contentsOf: errorFile, encoding: .utf8),
        )
    }
}
