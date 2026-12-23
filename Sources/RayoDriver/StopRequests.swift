#if os(Windows)
import CRT
import WinSDK
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(Darwin)
import Darwin
#endif
import Foundation
internal import Synchronization

/// The requests to stop that `rayo` gets while it runs a command: the signals SIGINT, SIGQUIT, SIGTERM and SIGHUP,
/// and on Windows the events of its console.
///
/// A request cancels the command, which ends the process it is running and removes its temporary files, and then ends
/// `rayo` as it would have ended it at first. While the user's program is attached to the terminal, an interrupt
/// typed there reaches the program too, which may handle it, so `rayo` leaves the interrupt to the program.
public final class StopRequests: Sendable {
    private let state = Mutex(State.idle)

    /// Takes the requests over from the system until the process ends. Make only one, before anything starts a
    /// thread: a signal still ends the process through a thread started earlier.
    public init() {
        listen()
    }

    /// Runs `command` to its end, and returns its result. Where a request stopped the command, the process ends
    /// instead.
    func run(_ command: @escaping @Sendable () async -> CommandResult) async -> CommandResult {
        // Start the command, so that a request from now on cancels it.
        let running = state.withLock { state in
            let running = Task(operation: command)
            state = .running(running)
            return running
        }
        let result = await running.value

        // End as the request asked, now that nothing is left to clean up.
        let request = state.withLock { state -> StopRequest? in
            guard case .stopping(let request) = state else {
                state = .idle
                return nil
            }
            return request
        }
        request?.endProcess()
        return result
    }

    /// Leaves interrupts to the user's program, which is about to run attached to the terminal.
    func leaveInterruptsToProgram() {
        state.withLock { state in
            if case .running(let command) = state {
                state = .programAttached(command)
            }
        }
    }

    /// Has an interrupt stop the command again, now that the user's program has ended.
    func takeInterruptsBack() {
        state.withLock { state in
            if case .programAttached(let command) = state {
                state = .running(command)
            }
        }
    }

    /// Stops what `rayo` is doing, as `request` asks.
    private func receive(_ request: StopRequest) {
        // Find the command to cancel, if the request is one to act on.
        let command = state.withLock { state -> Task<CommandResult, Never>? in
            switch state {
            // Without a command there is nothing to clean up.
            case .idle:
                request.endProcess()
            // The program gets the interrupt as well, and `rayo` ends once the program does.
            case .programAttached where request.isInterrupt:
                return nil
            case .running(let command),
                .programAttached(let command):
                state = .stopping(request)
                return command
            // The first request decides how `rayo` ends.
            case .stopping:
                return nil
            }
        }

        // Cancelling runs code of the command's own, so the state is unlocked first.
        command?.cancel()
    }
}

extension StopRequests {
    /// What `rayo` is doing when a request comes.
    private enum State {
        case idle
        case running(Task<CommandResult, Never>)
        case programAttached(Task<CommandResult, Never>)
        case stopping(StopRequest)
    }
}

#if os(Windows)
/// A console event that asks `rayo` to stop.
private struct StopRequest {
    let event: DWORD

    /// Whether the event comes from Ctrl-C or Ctrl-Break, which a program may handle and go on.
    var isInterrupt: Bool {
        event == DWORD(CTRL_C_EVENT) || event == DWORD(CTRL_BREAK_EVENT)
    }

    /// Ends the process with the code that Windows gives one that such an event ends.
    func endProcess() -> Never {
        exit(Int32(bitPattern: Termination.interruptedCode))
    }
}

extension StopRequests {
    /// The requests that the console's events go to, since Windows calls their handler with nothing but the event.
    private static let listening = Mutex<StopRequests?>(nil)

    /// Handles each event of the console. Windows calls it on a thread of its own.
    private static let handler: PHANDLER_ROUTINE = { event in
        // Pass the event on.
        let request = StopRequest(event: event)
        StopRequests.listening.withLock { $0 }?.receive(request)

        // Windows ends the process once the handler returns from an event such as the console's closing, so the
        // handler leaves it to the command's end to end the process.
        if !request.isInterrupt {
            Sleep(INFINITE)
        }
        return true
    }

    /// Has the console's events come here. A process that `rayo` starts doesn't inherit the handler.
    private func listen() {
        Self.listening.withLock { $0 = self }
        SetConsoleCtrlHandler(Self.handler, true)
    }
}
#else
/// A signal that asks `rayo` to stop.
private struct StopRequest {
    let signal: Int32

    /// The signals that ask a process to stop, and end one that doesn't handle them.
    static let signals = [SIGINT, SIGQUIT, SIGTERM, SIGHUP]

    /// Whether the signal is one that a key sends to every process of the terminal's foreground.
    var isInterrupt: Bool {
        signal == SIGINT || signal == SIGQUIT
    }

    /// Ends the process by the signal.
    func endProcess() -> Never {
        // A thread that runs tasks can't send itself a signal on macOS, so start a thread that can.
        Thread.detachNewThread {
            // Let the signal through again on this thread, and send it.
            var signals = Self.set(of: [signal])
            pthread_sigmask(SIG_UNBLOCK, &signals, nil)
            raise(signal)

            // The first process of a container outlives the signal, so it exits as a shell reports the signal.
            exit(128 + signal)
        }

        // Do nothing more until that ends the process.
        while true {
            sleep(1)
        }
    }

    /// The set that holds `signals`, as the C library takes it.
    static func set(of signals: [Int32]) -> sigset_t {
        var set = sigset_t()
        sigemptyset(&set)
        for signal in signals {
            sigaddset(&set, signal)
        }
        return set
    }
}

extension StopRequests {
    /// Has the signals come here, but for one that `rayo` was started to ignore, as `nohup` has it ignore SIGHUP.
    private func listen() {
        // Hold the signals back in this thread and every one started from it.
        var blocked = StopRequest.set(of: StopRequest.signals)
        pthread_sigmask(SIG_BLOCK, &blocked, nil)

        // Leave the ignored ones ignored; waiting for none of the signals would be an error.
        let signals = StopRequest.signals.filter { !Self.isIgnored($0) }
        guard !signals.isEmpty else {
            return
        }

        // Take each of the others as it comes, on a thread of its own. The processes `rayo` starts hold none back.
        Thread.detachNewThread {
            var awaited = StopRequest.set(of: signals)
            while true {
                var received: Int32 = 0
                if sigwait(&awaited, &received) == 0 {
                    self.receive(StopRequest(signal: received))
                }
            }
        }
    }

    /// Whether this process ignores `number`, a signal it doesn't handle.
    private static func isIgnored(_ number: Int32) -> Bool {
        // The C library gives a signal's action only in return for a new one, so an ignored signal is ignored again.
        let action = signal(number, SIG_DFL)
        guard unsafeBitCast(action, to: Int.self) == unsafeBitCast(SIG_IGN, to: Int.self) else {
            return false
        }
        signal(number, SIG_IGN)
        return true
    }
}
#endif
