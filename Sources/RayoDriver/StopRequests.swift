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

    /// Takes the requests over from the system until the process ends. A process makes only one.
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
    let number: Int32

    /// The signals that ask a process to stop, and end one that doesn't handle them.
    static let signals = [SIGINT, SIGQUIT, SIGTERM, SIGHUP]

    /// Whether the signal is one that a key sends to every process of the terminal's foreground.
    var isInterrupt: Bool {
        number == SIGINT || number == SIGQUIT
    }

    /// Ends the process by the signal.
    func endProcess() -> Never {
        // A thread that runs tasks can't send itself a signal on macOS, so start a thread that can.
        Thread.detachNewThread {
            // Give the signal its default action again, let it through on this thread, and send it.
            signal(number, SIG_DFL)
            var signals = sigset_t()
            sigemptyset(&signals)
            sigaddset(&signals, number)
            pthread_sigmask(SIG_UNBLOCK, &signals, nil)
            raise(number)

            // The first process of a container outlives the signal, so it exits as a shell reports the signal.
            exit(128 + number)
        }

        // Do nothing more until that ends the process.
        while true {
            sleep(1)
        }
    }
}

extension StopRequests {
    /// The end of a pipe that `forwarding` writes to. A signal's handler gets nothing but the signal.
    private static let writeEnd = Atomic<Int32>(-1)

    /// Handles a signal by writing its number to the pipe, one of the few things that a handler may do, since it can
    /// interrupt any code. The code it interrupts still finds its own error in `errno`.
    private static let forwarding: @convention(c) (Int32) -> Void = { signal in
        let error = errno
        var number = UInt8(signal)
        _ = write(StopRequests.writeEnd.load(ordering: .relaxed), &number, 1)
        errno = error
    }

    /// Has the signals come here. A process that `rayo` starts doesn't inherit the handler.
    private func listen() {
        // Make the pipe that carries the signals, for this process alone. Without one, a signal ends `rayo` at once.
        var ends: [Int32] = [-1, -1]
        guard pipe(&ends) == 0 else {
            return
        }
        for end in ends {
            _ = fcntl(end, F_SETFD, FD_CLOEXEC)
        }
        let readEnd = ends[0]
        Self.writeEnd.store(ends[1], ordering: .relaxed)

        // Handle the signals, but for one that `rayo` was started to ignore, as `nohup` has it ignore SIGHUP.
        for number in StopRequest.signals {
            let action = signal(number, Self.forwarding)
            if unsafeBitCast(action, to: Int.self) == unsafeBitCast(SIG_IGN, to: Int.self) {
                signal(number, SIG_IGN)
            }
        }

        // Take each signal as it comes, on a thread that may wait for one.
        Thread.detachNewThread {
            var number: UInt8 = 0
            while true {
                if read(readEnd, &number, 1) == 1 {
                    self.receive(StopRequest(number: Int32(number)))
                }
            }
        }
    }
}
#endif
