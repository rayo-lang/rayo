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
/// a process the default action for every signal, so it runs only the processes on Windows.
struct StartedProcess: ~Copyable {
    let id: pid_t
    private let leadsProcessGroup: Bool

    /// Starts `executable` with `arguments`, in exactly `environment`, with copies of `descriptors` as its standard
    /// input, output and error. Puts it in a process group of its own where `leadsProcessGroup` says so.
    init(
        executable: borrowing URL,
        arguments: borrowing [String],
        environment: borrowing [String: String],
        descriptors: borrowing [3 of Int32],
        leadsProcessGroup: consuming Bool,
    ) throws {
        // Say which files the process gets.
        var files = Self.noFileActions
        try Self.check(posix_spawn_file_actions_init(&files))
        defer {
            posix_spawn_file_actions_destroy(&files)
        }
        try Self.addStandardStreams(descriptors, to: &files)

        // Say how it differs from `rayo` in the rest.
        var attributes = Self.noAttributes
        try Self.check(posix_spawnattr_init(&attributes))
        defer {
            posix_spawnattr_destroy(&attributes)
        }
        try Self.setAttributes(&attributes, leadsProcessGroup: copy leadsProcessGroup)

        // Start it.
        let path = executable.path
        let variables = environment.map { "\($0.key)=\($0.value)" }
        var id: pid_t = 0
        try Self.check(Self.withCStrings([path] + copy arguments) { arguments in
            Self.withCStrings(variables) { variables in
                posix_spawn(&id, path, &files, &attributes, arguments, variables)
            }
        })
        self.id = id
        self.leadsProcessGroup = leadsProcessGroup
    }

    /// Waits for the process to end, clears it away, and returns how it ended. Cancelling the task asks the process,
    /// or the whole group it leads, to end, and kills it where it doesn't within `limit`.
    consuming func end(killingAfter limit: consuming Duration) async -> Termination {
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
        return Self.clearAway(id)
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

    /// Gives the process copies of `descriptors` as its standard input, output and error, and no other file.
    private static func addStandardStreams(
        _ descriptors: borrowing [3 of Int32],
        to files: inout FileActions,
    ) throws {
        // A copy stays open in the process, though the descriptor it is made from closes.
        for stream in descriptors.indices {
            try check(posix_spawn_file_actions_adddup2(&files, descriptors[stream], Int32(stream)))
        }

        // Close every other file, one that `rayo` was started with included. macOS does so by an attribute. musl has
        // no way to, so there the process keeps a file that isn't marked to close.
        #if canImport(Glibc)
        try check(posix_spawn_file_actions_addclosefrom_np(&files, Int32(descriptors.count)))
        #endif
    }

    /// Has the process start with no signal held back, and lead a process group where `leadsProcessGroup` says so.
    private static func setAttributes(
        _ attributes: inout Attributes,
        leadsProcessGroup: consuming Bool,
    ) throws {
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
                // A signal that `rayo` handles on this thread interrupts the wait.
                var end = siginfo_t()
                while waitid(P_PID, id_t(id), &end, WEXITED | WNOWAIT) == -1 && errno == EINTR {}
                continuation.resume()
            }
        }
    }

    /// Has the system forget the process `id`, which has ended, and returns how it ended.
    private static func clearAway(_ id: borrowing pid_t) -> Termination {
        // Ask the system for the end.
        var status: Int32 = 0
        while waitpid(id, &status, 0) == -1 && errno == EINTR {}

        // The low seven bits hold the signal that ended the process, or 0 where it exited with the code above them.
        let signal = status & 0x7F
        return signal == 0 ? .exited(status >> 8 & 0xFF) : .signaled(signal)
    }

    /// Fails with the error `code` that a call returned, unless it is 0.
    private static func check(_ code: consuming Int32) throws {
        guard code == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EINVAL)
        }
    }
}
#endif
