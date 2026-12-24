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
struct OutputFiles: ~Copyable {
    private let outputFile: URL
    private let errorFile: URL

    let output: FileHandle
    let errors: FileHandle

    /// Makes the files in `directory`, and opens them.
    init(in directory: borrowing URL) throws {
        // Make each file.
        let outputFile = try emptyFile(for: "stdout", in: directory)
        let errorFile = try emptyFile(for: "stderr", in: directory)

        // Open each for the run to write to.
        let output = try FileHandle(forWritingTo: outputFile)
        let errors = try FileHandle(forWritingTo: errorFile)

        // Keep them all, now that nothing can fail.
        self.outputFile = outputFile
        self.errorFile = errorFile
        self.output = output
        self.errors = errors
    }

    /// Closes the files, and gives what a run that ended with `exitCode` wrote to them.
    consuming func result(exitCode: consuming Int32) throws -> CommandResult {
        // The files are read once this process holds them open no longer.
        try output.close()
        try errors.close()

        // Read each.
        return CommandResult(
            exitCode: exitCode,
            output: try String(contentsOf: outputFile, encoding: .utf8),
            errors: try String(contentsOf: errorFile, encoding: .utf8),
        )
    }
}
