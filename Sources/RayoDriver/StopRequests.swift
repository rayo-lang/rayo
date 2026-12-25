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
internal import Subprocess
internal import Synchronization

/// The requests to stop that `rayo` gets while it runs a command: the signals SIGINT, SIGQUIT, SIGTERM and SIGHUP,
/// and on Windows the events of its console.
///
/// A request cancels the command, which ends the process it is running and removes its temporary files, and then ends
/// `rayo` as it would have ended it at first. Once the user's program runs attached to the terminal, an interrupt
/// typed there reaches the program too, which may handle it, so `rayo` leaves every later interrupt to the program.
public final class StopRequests: Sendable {
    /// Whose interrupts are. The system's handlers ask it as a request comes, and they get nothing that could lead
    /// them to an instance.
    private static let interruptOwner = InterruptOwner()

    private let state = Mutex(State.idle)

    /// Takes the requests over from the system until the process ends. A process makes only one.
    public init() {
        listen()
    }

    /// Runs `command` to its end, and returns its result. Where a request stopped the command, the process ends
    /// instead.
    func run(
        _ command: consuming @escaping @Sendable () async -> Result<Int32, CommandError>,
    ) async -> Result<Int32, CommandError> {
        // Start the command, so that a request from now on cancels it.
        let running = state.withLock { state in
            let running = Task(operation: command)
            state = .running(running)
            return running
        }

        // Wait for its end.
        let result = await running.value

        // End as the request asked, now that nothing is left to clean up.
        let request = state.withLock { state -> StopRequest? in
            // A command that no request stopped leaves the process to go on.
            guard case .stopping(let request) = state else {
                state = .idle
                return nil
            }
            return request
        }
        request?.endProcess()
        return result
    }

    /// Stops the command where an interrupt ended a tool, as `termination` tells, and returns whether one did. An
    /// interrupt from the terminal reaches `rayo` too, but the tool may end before `rayo` hears of it.
    func receiveInterrupt(thatEndedTool termination: borrowing Termination) -> Bool {
        // Find the interrupt that ended the tool, where one did.
        guard let interrupt = StopRequest(interruptThatCaused: copy termination) else {
            return false
        }

        // Stop the command for it.
        receive(interrupt)
        return true
    }

    /// Stops what `rayo` is doing, as `request` asks.
    private func receive(_ request: consuming StopRequest) {
        // Find the command to cancel.
        let command = state.withLock { state -> Task<Result<Int32, CommandError>, Never>? in
            switch state {
            // Without a command there is nothing to clean up.
            case .idle:
                request.endProcess()
            // The command ends `rayo` once it has cleaned up.
            case .running(let command):
                state = .stopping(copy request)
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
        case running(Task<Result<Int32, CommandError>, Never>)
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

    init(event: DWORD) {
        self.event = event
    }

    /// The interrupt that ended a process as `termination` tells, or nil where none did.
    init?(interruptThatCaused termination: Termination) {
        guard termination == .raisedException(Termination.interruptedCode) else {
            return nil
        }
        self.init(event: DWORD(CTRL_C_EVENT))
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
        // An attached program gets the event too, so leave an interrupt to it, and give it time to end by any other
        // event before `rayo` ends it.
        let request = StopRequest(event: event)
        if interruptOwner.isProgram {
            if request.isInterrupt {
                return true
            }
            Sleep(DWORD(ChildProcess.timeToEnd.components.seconds * 1_000))
        }

        // Pass the event on.
        listening.withLock { $0 }?.receive(request)

        // Windows ends the process once the handler returns from an event such as the console's closing, so the
        // handler leaves it to the command's end to end the process.
        if !request.isInterrupt {
            Sleep(INFINITE)
        }
        return true
    }

    /// Changes nothing before the user's program runs: Windows can't pass an interrupt on to a single process, so one
    /// that comes as the program starts stops the command.
    func holdInterruptsForProgram() {}

    /// Leaves interrupts to the user's program, which now runs attached to the terminal.
    func leaveInterrupts(to _: borrowing ProcessIdentifier) {
        // Nothing was held, so there is nothing to pass on.
        _ = Self.interruptOwner.programDidStart()
    }

    /// Has an interrupt stop the command again where the user's program never started.
    func takeInterruptsBackUnlessStarted() {
        // Nothing was held, so nothing stops the command now.
        _ = Self.interruptOwner.takeBackUnlessStarted()
    }

    /// Has the console's events come here. A process that `rayo` starts doesn't inherit the handler.
    private func listen() {
        _ = Self.interruptOwner.takeBackUnlessStarted()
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

    init(number: Int32) {
        self.number = number
    }

    /// The interrupt that ended a process as `termination` tells, or nil where none did.
    init?(interruptThatCaused termination: Termination) {
        guard case .signaled(let number) = termination, Self(number: number).isInterrupt else {
            return nil
        }
        self.init(number: number)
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
    /// interrupt any code.
    private static let forwarding: @convention(c) (Int32) -> Void = { signal in
        // An attached program gets an interrupt too, so leave it to the program, or hold it for one that is starting.
        let request = StopRequest(number: signal)
        guard !request.isInterrupt || interruptOwner.rayoTakes(signal) else {
            return
        }

        // Write the number, and leave the interrupted code the error it may be about to read.
        let error = errno
        var number = UInt8(signal)
        _ = write(writeEnd.load(ordering: .relaxed), &number, 1)
        errno = error
    }

    /// Holds an interrupt that comes from now on for the user's program, which is about to start.
    func holdInterruptsForProgram() {
        Self.interruptOwner.programWillStart()
    }

    /// Leaves interrupts to the user's program, which now runs as `program`, attached to the terminal, and passes on
    /// one that was held. A program that ran by the time it came gets it twice, since nothing tells whether it did.
    func leaveInterrupts(to program: borrowing ProcessIdentifier) {
        let held = Self.interruptOwner.programDidStart()
        if let held {
            kill(program.value, held)
        }
    }

    /// Has an interrupt stop the command again where the user's program never started. One that was held for the
    /// program stops it now.
    func takeInterruptsBackUnlessStarted() {
        if let held = Self.interruptOwner.takeBackUnlessStarted() {
            receive(StopRequest(number: held))
        }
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

        // Give the handler what it reads now: a global that is first used in it would be made in it, which isn't safe.
        let readEnd = ends[0]
        Self.writeEnd.store(ends[1], ordering: .relaxed)
        _ = Self.interruptOwner.takeBackUnlessStarted()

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
