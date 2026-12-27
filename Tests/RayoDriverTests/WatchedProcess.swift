#if !os(Windows)
import Foundation
import Testing

/// A test's hold on a process that waits, through two named pipes. The process writes its ID to `reports` and then
/// reads `hold`, which gives nothing until the test lets go. A process that is still there then writes one line more.
///
/// Each wait ends with something the process does, or with its end, so no test depends on how fast the host is.
struct WatchedProcess {
    /// The pipe that the process reads as it waits.
    let hold: URL
    /// The pipe that the process writes to.
    let reports: URL

    private let holdEnd: FileHandle
    private let reportsReadEnd: FileHandle
    private let reportsWriteEnd: FileHandle

    /// Makes the pipes in `directory`.
    init(in directory: borrowing URL) throws {
        // Make each under a name of its own.
        hold = directory.appendingPathComponent("hold")
        reports = directory.appendingPathComponent("reports")
        for pipe in [hold, reports] {
            try Self.check(mkfifo(pipe.path, 0o600))
        }

        // An end that both reads and writes keeps `hold` open, whether or not the process has opened it.
        holdEnd = try Self.open(hold, O_RDWR)

        // A read end opens before there is a writer only where it needn't wait for one. It waits for what it reads.
        reportsReadEnd = try Self.open(reports, O_RDONLY | O_NONBLOCK)
        try Self.check(fcntl(reportsReadEnd.fileDescriptor, F_SETFL, 0))

        // The test's own write end keeps `reports` from ending before the process opens it.
        reportsWriteEnd = try Self.open(reports, O_WRONLY)
    }

    /// A script that has a shell be the process. The pipes' paths must need no quotes.
    var script: String {
        "exec 3>\(reports.path) 4<\(hold.path); echo $$ >&3; read line <&4; echo outlived >&3"
    }

    /// Closes the test's own write end of `reports`, which then ends once every process that has it open has ended.
    func leaveReportsToProcesses() throws {
        try reportsWriteEnd.close()
    }

    /// Waits for the process to report its ID, and returns it, or nil where `reports` ended first.
    func processID() throws -> pid_t? {
        // Read a byte at a time, so that what follows the line is left for later.
        var line = Data()
        while let byte = try reportsReadEnd.read(upToCount: 1), byte != Data("\n".utf8) {
            line += byte
        }
        return pid_t(String(decoding: line, as: UTF8.self))
    }

    /// Lets go of the process, waits for it to end, and returns what it wrote after its ID. That includes a line of its
    /// own where nothing had ended the process before.
    func releaseToEnd() throws -> String {
        try holdEnd.close()
        return String(decoding: try reportsReadEnd.readToEnd() ?? Data(), as: UTF8.self)
    }

    /// Opens the pipe at `url` as `flags` say. No other process that the tests start inherits the descriptor.
    private static func open(_ url: borrowing URL, _ flags: consuming Int32) throws -> FileHandle {
        let descriptor = Foundation.open(url.path, flags | O_CLOEXEC)
        try check(descriptor)
        return FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
    }

    /// Fails with the system's error where a call to it returned `result` for one.
    private static func check(_ result: borrowing Int32) throws {
        guard result != -1 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
    }
}

/// Runs `wait`, which blocks its thread, on a thread of its own, so that the tasks it waits for can go on.
func onThreadOfItsOwn<Value: Sendable>(_ wait: @escaping @Sendable () throws -> Value) async throws -> Value {
    try await withCheckedThrowingContinuation { continuation in
        Thread.detachNewThread {
            continuation.resume(with: Result(catching: wait))
        }
    }
}
#endif
