#if !os(Windows)
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(Darwin)
import Darwin
#endif
import Foundation
internal import Synchronization

/// A process that `rayo` started on macOS or Linux and hasn't cleared away yet, so its ID is no other process's.
///
/// It ignores each signal that `rayo` ignores, as a command that `nohup` starts ignores SIGHUP. swift-subprocess gives
/// a process the default action for every signal, so it runs only the processes on Windows. SIGCHLD is the exception,
/// which `Driver.keepEndedProcesses` has `rayo` stop ignoring.
struct StartedProcess: ~Copyable {
    let id: pid_t
    private let path: String
    private let leadsProcessGroup: Bool

    /// Starts `executable` with `arguments`, in exactly `environment`, with copies of `descriptors` as its standard
    /// input, output and error. Puts it in a process group of its own where `leadsProcessGroup` says so.
    init(
        executable: borrowing URL,
        arguments: borrowing [String],
        environment: borrowing [String: String],
        descriptors: borrowing [3 of Int32],
        leadsProcessGroup: consuming Bool,
    ) throws(ProcessError) {
        // Start the process.
        let path = executable.path
        do throws(SystemError) {
            id = try Self.start(
                path,
                arguments: [path] + copy arguments,
                variables: environment.map { "\($0.key)=\($0.value)" },
                descriptors: descriptors,
                leadsProcessGroup: copy leadsProcessGroup,
            )
        } catch {
            throw ProcessError(message: "can't start '\(path)': \(error.reason)")
        }

        // Keep what its end needs.
        self.path = path
        self.leadsProcessGroup = leadsProcessGroup
    }

    /// Waits for the process to end, clears it away, and returns how it ended. Cancelling the task asks the process,
    /// or the whole group it leads, to end, and kills it where it doesn't within `limit`.
    consuming func end(killingAfter limit: consuming Duration) async throws(ProcessError) -> Termination {
        // Wait for the end, and ask for it where the task is cancelled.
        let id = id
        let target = leadsProcessGroup ? -id : id
        let killing = Mutex<Task<Void, Never>?>(nil)
        await withTaskCancellationHandler {
            await Self.waitForEnd(of: id)
        } onCancel: { [limit] in
            kill(target, SIGTERM)
            killing.withLock { killing in
                killing = Task {
                    // The process ended in time where this task was cancelled.
                    guard (try? await Task.sleep(for: limit)) != nil else {
                        return
                    }
                    kill(target, SIGKILL)
                }
            }
        }

        // Clear the process away only once nothing signals it, since another process may get its ID then.
        let lastKilling = killing.withLock { $0 }
        lastKilling?.cancel()
        await lastKilling?.value
        do throws(SystemError) {
            return try Self.clearAway(id)
        } catch {
            throw ProcessError(message: "can't tell how '\(path)' ended: \(error.reason)")
        }
    }
}

/// Why `rayo` couldn't start a process, or couldn't tell how it ended.
struct ProcessError: LocalizedError {
    var message: String

    var errorDescription: String? { message }
}

/// The error that a call to the system gave.
private struct SystemError: Error {
    var code: Int32

    /// The error in the system's words.
    var reason: String {
        String(cString: strerror(code))
    }
}

extension StartedProcess {
    // What a process does with its files as it starts, and what else it starts with, before either is set up.
    #if canImport(Darwin)
    private static var noFileActions: posix_spawn_file_actions_t? { nil }
    private static var noAttributes: posix_spawnattr_t? { nil }
    private typealias FileActions = posix_spawn_file_actions_t?
    private typealias Attributes = posix_spawnattr_t?
    #else
    private static var noFileActions: posix_spawn_file_actions_t { .init() }
    private static var noAttributes: posix_spawnattr_t { .init() }
    private typealias FileActions = posix_spawn_file_actions_t
    private typealias Attributes = posix_spawnattr_t
    #endif

    /// Starts the executable at `path` with `arguments`, its name among them, and with `variables`, each written
    /// `name=value`, as its environment, and returns its ID.
    private static func start(
        _ path: borrowing String,
        arguments: borrowing [String],
        variables: borrowing [String],
        descriptors: borrowing [3 of Int32],
        leadsProcessGroup: consuming Bool,
    ) throws(SystemError) -> pid_t {
        // Say which files the process gets.
        var files = noFileActions
        try check(posix_spawn_file_actions_init(&files))
        defer {
            posix_spawn_file_actions_destroy(&files)
        }
        try addStandardStreams(descriptors, to: &files)

        // Say how it differs from `rayo` in the rest.
        var attributes = noAttributes
        try check(posix_spawnattr_init(&attributes))
        defer {
            posix_spawnattr_destroy(&attributes)
        }
        try setAttributes(&attributes, leadsProcessGroup: leadsProcessGroup)

        // Start it.
        var id: pid_t = 0
        try check(withCStrings(arguments) { arguments in
            withCStrings(variables) { variables in
                posix_spawn(&id, copy path, &files, &attributes, arguments, variables)
            }
        })
        return id
    }

    /// Gives the process copies of `descriptors` as its standard input, output and error, and no other file.
    private static func addStandardStreams(
        _ descriptors: borrowing [3 of Int32],
        to files: inout FileActions,
    ) throws(SystemError) {
        // A copy stays open in the process, though the descriptor it is made from closes.
        for stream in descriptors.indices {
            try check(posix_spawn_file_actions_adddup2(&files, descriptors[stream], Int32(stream)))
        }

        // Close every other file, one that `rayo` was started with included. macOS does so by an attribute.
        #if canImport(Glibc)
        try check(posix_spawn_file_actions_addclosefrom_np(&files, Int32(descriptors.count)))
        #elseif canImport(Musl)
        markFilesToClose(from: Int32(descriptors.count))
        #endif
    }

    #if canImport(Musl)
    /// Marks each file that `rayo` has open, from the descriptor `first` on, to close in the processes it starts, since
    /// musl can't have a process close them all.
    private static func markFilesToClose(from first: borrowing Int32) {
        // Linux lists the open descriptors by number.
        let names = (try? FileManager.default.contentsOfDirectory(atPath: "/proc/self/fd")) ?? []
        for descriptor in names.compactMap({ Int32($0) }) where descriptor >= first {
            _ = fcntl(descriptor, F_SETFD, FD_CLOEXEC)
        }
    }
    #endif

    /// Has the process start with no signal held back, and lead a process group where `leadsProcessGroup` says so.
    private static func setAttributes(
        _ attributes: inout Attributes,
        leadsProcessGroup: consuming Bool,
    ) throws(SystemError) {
        // The thread that starts the process may hold signals back, so say that the process holds none. Their actions
        // aren't set: the system then keeps an ignored signal ignored, and resets one that `rayo` handles.
        var flags = POSIX_SPAWN_SETSIGMASK
        var heldBack = sigset_t()
        sigemptyset(&heldBack)
        try check(posix_spawnattr_setsigmask(&attributes, &heldBack))

        // Make a group for it.
        if leadsProcessGroup {
            flags |= POSIX_SPAWN_SETPGROUP
            try check(posix_spawnattr_setpgroup(&attributes, 0))
        }

        // Close the files that aren't its standard streams.
        #if canImport(Darwin)
        flags |= POSIX_SPAWN_CLOEXEC_DEFAULT
        #endif
        try check(posix_spawnattr_setflags(&attributes, Int16(flags)))
    }

    /// Runs `body` on `strings` as an array of C strings that ends with a null pointer.
    private static func withCStrings<Value>(
        _ strings: borrowing [String],
        _ body: borrowing ([UnsafeMutablePointer<CChar>?]) -> Value,
    ) -> Value {
        // Copy the strings, and free the copies once the body ends.
        let copies = strings.map { strdup($0) }
        defer {
            for string in copies {
                free(string)
            }
        }
        return body(copies + [nil])
    }

    /// Waits until the process `id` has ended, and leaves it to be cleared away.
    private static func waitForEnd(of id: borrowing pid_t) async {
        // The wait blocks its thread, so it gets a thread of its own.
        await withCheckedContinuation { [id = copy id] continuation in
            Thread.detachNewThread {
                // A signal that `rayo` handles on this thread interrupts the wait. Any other error is `clearAway`'s to
                // report, which meets it too.
                var end = siginfo_t()
                while waitid(P_PID, id_t(id), &end, WEXITED | WNOWAIT) == -1 && errno == EINTR {}
                continuation.resume()
            }
        }
    }

    /// Has the system forget the process `id`, which has ended, and returns how it ended.
    private static func clearAway(_ id: borrowing pid_t) throws(SystemError) -> Termination {
        // Ask the system for the end, again where a signal that `rayo` handles interrupts the call.
        var status: Int32 = 0
        while waitpid(id, &status, 0) == -1 {
            let code = errno
            guard code == EINTR else {
                throw SystemError(code: code)
            }
        }

        // The low seven bits hold the signal that ended the process, or 0 where it exited with the code above them.
        let signal = status & 0x7F
        return signal == 0 ? .exited(status >> 8 & 0xFF) : .signaled(signal)
    }

    /// Fails with the error `code` that a call returned, unless it is 0.
    private static func check(_ code: consuming Int32) throws(SystemError) {
        guard code == 0 else {
            throw SystemError(code: code)
        }
    }
}
#endif
