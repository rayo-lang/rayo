#if !os(Windows)
import Foundation
import Testing
import ToolStandIn

/// How the built `rayo` ends when a signal asks it to stop.
struct StopSignalTests {
    @Test(arguments: [SIGTERM, SIGHUP])
    func `a signal to 'rayo run' ends the program, removes the temporary files and ends rayo`(signal: Int32) throws {
        try withTemporaryDirectory { directory in
            // Start a program that waits for a signal.
            _ = try save(Self.waitingProgram, as: "main.rayo", in: directory)
            let run = try RunningRayo(["run", "main.rayo"], in: directory)
            _ = try run.waitingProcessID()
            #expect(try run.temporaryFiles() != [])

            // Signal `rayo` alone, as `kill` does.
            kill(run.processID, signal)
            #expect(run.end() == .signaled(signal))
            #expect(try run.watched.releaseToEnd() == "")
            #expect(try run.temporaryFiles() == [])
        }
    }

    @Test func `a program that doesn't end when rayo asks it to is killed`() throws {
        try withTemporaryDirectory { directory in
            // Start a program that holds SIGTERM back.
            let source = Self.program(holdingBack: SIGTERM, then: Self.waiting)
            _ = try save(source, as: "main.rayo", in: directory)
            let run = try RunningRayo(["run", "main.rayo"], in: directory)
            _ = try run.waitingProcessID()

            // Only a kill ends it.
            kill(run.processID, SIGTERM)
            #expect(run.end() == .signaled(SIGTERM))
            #expect(try run.watched.releaseToEnd() == "")
            #expect(try run.temporaryFiles() == [])
        }
    }

    @Test(arguments: [SIGINT, SIGQUIT])
    func `a program that handles an interrupt from the terminal gets it, and rayo gives its exit code`(
        signal: Int32,
    ) throws {
        try withTemporaryDirectory { directory in
            // Start a program that waits for the interrupt and then exits with a code of its own.
            let statements = """
                var received: CInt = 0
                _ = unsafe sigwait(ptr(to: signals[0]), ptr(to: mutable received))
                print(Int(received))
                unsafe exit(7)
                """
            let source = Self.program(holdingBack: signal, then: statements)
            _ = try save(source, as: "main.rayo", in: directory)
            let run = try RunningRayo(["run", "main.rayo"], in: directory)
            _ = try run.waitingProcessID()

            // Signal the whole process group, as the terminal does.
            kill(-run.processID, signal)
            #expect(run.end() == .exited(7))
            #expect(try run.watched.releaseToEnd() == "\(signal)\n")
            #expect(try run.temporaryFiles() == [])
        }
    }

    @Test(arguments: [SIGINT, SIGQUIT])
    func `an interrupt that comes as the program starts is the program's, and rayo gives its exit code`(
        signal: consuming Int32,
    ) throws {
        try withTemporaryDirectory { directory in
            // Start a program that interrupts the whole process group at once, often before `rayo` knows that it runs.
            let kill = "extern(c) func kill(_ process: CInt, _ signal: CInt) -> CInt\n"
            let statements = """
                _ = unsafe kill(0, \(signal))
                var received: CInt = 0
                _ = unsafe sigwait(ptr(to: signals[0]), ptr(to: mutable received))
                unsafe exit(7)
                """
            let source = Self.program(holdingBack: signal, then: statements)
            _ = try save(kill + source, as: "main.rayo", in: directory)
            let run = try RunningRayo(["run", "main.rayo"], in: directory)

            // The program handles it, and `rayo` goes on until the program's end.
            #expect(run.end() == .exited(7))
            #expect(try String(contentsOf: run.errors, encoding: .utf8) == "")
            #expect(try run.temporaryFiles() == [])
        }
    }

    @Test(arguments: [SIGINT, SIGQUIT, SIGTERM, SIGHUP])
    func `a signal during the link ends clang and the linker it runs, and removes the temporary files`(
        signal: Int32,
    ) throws {
        try withTemporaryDirectory { directory in
            // Link with a clang that starts a linker that waits, and stays to wait for it.
            let linker = try WatchedProcess(in: directory)
            let clang = "sh -c '\(linker.script)'; exit 1"
            let run = try Self.link(with: ToolStandIn([], then: .runScript(clang)), in: directory, watching: linker)
            _ = try run.waitingProcessID()
            #expect(try run.temporaryFiles() != [])

            // Signal `rayo` alone, so that only `rayo` can end the others.
            kill(run.processID, signal)
            #expect(run.end() == .signaled(signal))
            #expect(try linker.releaseToEnd() == "")
            #expect(try run.temporaryFiles() == [])
        }
    }

    @Test func `a linker that outlives clang and holds SIGTERM back is killed before the files are removed`() throws {
        try withTemporaryDirectory { directory in
            // Put a clang beside a `rayo`, which ends as soon as it is asked to, while its linker goes on.
            let linker = try WatchedProcess(in: directory)
            let clang = "trap 'exit 1' TERM; sh -c 'trap \"\" TERM; \(linker.script)' & wait"
            let run = try Self.link(with: ToolStandIn([], then: .runScript(clang)), in: directory, watching: linker)
            _ = try run.waitingProcessID()

            // Only a kill ends the linker.
            kill(run.processID, SIGTERM)
            #expect(run.end() == .signaled(SIGTERM))
            #expect(try linker.releaseToEnd() == "")
            #expect(try run.temporaryFiles() == [])
        }
    }

    @Test func `an interrupt from the terminal while rayoc runs ends rayo, which writes nothing`() throws {
        try withTemporaryDirectory { directory in
            // Start a `rayoc` that waits.
            let watched = try WatchedProcess(in: directory)
            let compiler = try install(ToolStandIn([], then: .runScript(watched.script)), as: "rayoc", in: directory)
            _ = try save("func main() {}", as: "main.rayo", in: directory)
            let run = try RunningRayo(
                ["run", "main.rayo"],
                in: directory,
                environment: ["RAYOC": compiler.path],
                watching: watched,
            )
            _ = try run.waitingProcessID()

            // Signal the whole process group, as the terminal does.
            kill(-run.processID, SIGINT)
            #expect(run.end() == .signaled(SIGINT))
            #expect(try watched.releaseToEnd() == "")
            #expect(try String(contentsOf: run.errors, encoding: .utf8) == "")
            #expect(try run.temporaryFiles() == [])
        }
    }

    @Test(arguments: ["rayoc", "clang"])
    func `a tool that an interrupt ended stops the command, though rayo got no signal itself`(tool: String) throws {
        try withTemporaryDirectory { directory in
            // Have the tool end itself as an interrupt would, and the tools before it do their work.
            let interrupted = ToolStandIn([], then: .signal(SIGINT))
            let run = if tool == "clang" {
                try Self.link(with: interrupted, in: directory)
            } else {
                try RunningRayo(
                    ["run", save("func main() {}", as: "main.rayo", in: directory)],
                    in: directory,
                    environment: ["RAYOC": install(interrupted, as: tool, in: directory).path],
                )
            }

            // `rayo` ends as if the interrupt had come to it, and reports no failed tool.
            #expect(run.end() == .signaled(SIGINT))
            #expect(try String(contentsOf: run.errors, encoding: .utf8) == "")
            #expect(try run.temporaryFiles() == [])
        }
    }

    @Test func `a rayo started to ignore SIGHUP, as by 'nohup', goes on after one`() throws {
        try withTemporaryDirectory { directory in
            // Start `rayo` from a shell that ignores the signal, which `rayo` inherits.
            _ = try save(Self.waitingProgram, as: "main.rayo", in: directory)
            let run = try RunningRayo(
                ["-c", "trap '' HUP; exec \"$0\" run main.rayo", builtProduct("rayo").path],
                in: directory,
                running: URL(fileURLWithPath: "/bin/sh"),
            )
            let program = try run.waitingProcessID()

            // `rayo` still waits for its program, and gives how the program ended.
            kill(run.processID, SIGHUP)
            kill(program, SIGKILL)
            #expect(run.end() == .exited(128 + SIGKILL))
            #expect(try run.temporaryFiles() == [])
        }
    }

    @Test(arguments: [SIGINT, SIGQUIT, SIGTERM, SIGHUP, SIGUSR1])
    func `a program ignores a signal that rayo was started to ignore`(signal: Int32) throws {
        try withTemporaryDirectory { directory in
            // Save a program that sends itself the signal, and exits with a code of its own if it goes on.
            let source = """
                extern(c) func raise(_ signal: CInt) -> CInt
                extern(c) func exit(_ code: CInt)
                func main() {
                    _ = unsafe raise(\(signal))
                    unsafe exit(7)
                }
                """
            _ = try save(source, as: "main.rayo", in: directory)

            // Start `rayo` from a shell that ignores the signal, which `rayo` inherits.
            let run = try RunningRayo(
                ["-c", "trap '' \(signal); exec \"$0\" run main.rayo", builtProduct("rayo").path],
                in: directory,
                running: URL(fileURLWithPath: "/bin/sh"),
            )

            // The program goes on after the signal.
            #expect(run.end() == .exited(7))
            #expect(try String(contentsOf: run.errors, encoding: .utf8) == "")
        }
    }

    @Test func `cancelling the task that runs a command ends the process it is running`() async throws {
        try await withTemporaryDirectory { directory in
            // Start a `rayoc` that waits.
            let watched = try WatchedProcess(in: directory)
            let compiler = try install(ToolStandIn([], then: .runScript(watched.script)), as: "rayoc", in: directory)
            let source = try save("func main() {}", as: "main.rayo", in: directory)
            let command = Task {
                // A command that ends without a `rayoc` ends the wait for one too.
                let result = await rayoInThisProcess(["run", source], compiler: compiler)
                try watched.leaveReportsToProcesses()
                return result
            }
            _ = try #require(try await onThreadOfItsOwn { try watched.processID() })

            // The command stops, and says why.
            command.cancel()
            #expect(try await command.value ==
                CommandResult(exitCode: 1, output: "", errors: "rayo: the command was cancelled\n"))
            #expect(try await onThreadOfItsOwn { try watched.releaseToEnd() } == "")
        }
    }
}

extension StopSignalTests {
    /// Statements that wait until the test lets go of the program, and then tell the test that nothing ended it before.
    private static let waiting = "_ = unsafe getchar()\nprint(0)"

    /// A program that prints its process ID and then waits for a signal to end it.
    private static let waitingProgram = """
        extern(c) func getpid() -> CInt
        extern(c) func getchar() -> CInt
        func main() {
            print(Int(unsafe getpid()))
            \(waiting)
        }
        """

    /// Starts a `rayo run` in `directory` that links with `clang`, for a test that watches `watched`, or else the
    /// run's program.
    private static func link(
        with clang: borrowing ToolStandIn,
        in directory: consuming URL,
        watching watched: consuming WatchedProcess? = nil,
    ) throws -> RunningRayo {
        // `rayo` takes the clang beside it, so put a copy of it beside the stand-in.
        let bin = directory.appendingPathComponent("toolchain", isDirectory: true)
        let rayo = try copyRayo(into: bin)
        _ = try install(clang, as: "clang", in: bin)

        // The built `rayoc` compiles, so that the run gets as far as the link.
        _ = try save("func main() {}", as: "main.rayo", in: directory)
        return try RunningRayo(
            ["run", "main.rayo"],
            in: directory,
            running: rayo,
            environment: ["RAYOC": builtProduct("rayoc").path],
            watching: watched,
        )
    }

    /// A program that holds `signal` back, prints its process ID, and then does what `statements` say, which can wait
    /// for the signal in the set that `signals` holds.
    private static func program(holdingBack signal: Int32, then statements: String) -> String {
        // A signal set takes at most 128 bytes on the hosts `rayo` runs on.
        """
        extern(c) func getpid() -> CInt
        extern(c) func getchar() -> CInt
        extern(c) func exit(_ code: CInt)
        extern(c) func sigemptyset(_ set: *UInt64) -> CInt
        extern(c) func sigaddset(_ set: *UInt64, _ signal: CInt) -> CInt
        extern(c) func sigprocmask(_ how: CInt, _ set: *UInt64, _ old: *UInt64) -> CInt
        extern(c) func sigwait(_ set: *UInt64, _ signal: *CInt) -> CInt
        func main() {
            var signals: [16 of UInt64] = .init(repeating: 0)
            var old: [16 of UInt64] = .init(repeating: 0)
            _ = unsafe sigemptyset(ptr(to: mutable signals[0]))
            _ = unsafe sigaddset(ptr(to: mutable signals[0]), \(signal))
            _ = unsafe sigprocmask(\(SIG_BLOCK), ptr(to: signals[0]), ptr(to: mutable old[0]))
            print(Int(unsafe getpid()))
            \(statements)
        }
        """
    }
}

/// How a run of `rayo` ended.
private enum RunEnd: Equatable {
    case exited(Int32)
    case signaled(Int32)
}

/// A run of `rayo` that a test signals, in a process group of its own, as a shell runs a command.
private struct RunningRayo {
    /// The process that the run waits for. `rayo` reads and writes the same pipes, so its program can be the process,
    /// and the wait for the process's ID ends where `rayo` ends without starting it.
    let watched: WatchedProcess
    /// The file that takes the run's standard error.
    let errors: URL
    private let process = Process()
    /// The name of each file and directory that was, before the run, where `rayo` makes its temporary directories.
    private let earlierNames: Set<String>

    /// Starts the `rayo` at `executable` with `arguments` in `directory`, with `environment` added to the tests' own.
    /// The run waits for `watched`, or for a process that uses pipes made in `directory` where none is given.
    init(
        _ arguments: [String],
        in directory: URL,
        running executable: URL = builtProduct("rayo"),
        environment: [String: String] = [:],
        watching watched: WatchedProcess? = nil,
    ) throws {
        // Make the pipes, and the file for the errors.
        self.watched = try watched ?? WatchedProcess(in: directory)
        errors = directory.appendingPathComponent("errors")
        try Data().write(to: errors)

        // A killed `rayo` leaves its temporary directories behind, and this run may get the process ID it had.
        earlierNames = try Self.namesInTemporaryDirectory()

        // Start `rayo` on the pipes and the file, and leave the pipes to it.
        let input = try FileHandle(forReadingFrom: self.watched.hold)
        let output = try FileHandle(forWritingTo: self.watched.reports)
        process.executableURL = executable
        process.arguments = arguments
        process.currentDirectoryURL = directory
        process.environment = ProcessInfo.processInfo.environment.merging(environment) { _, new in new }
        process.standardInput = input
        process.standardOutput = output
        process.standardError = try FileHandle(forWritingTo: errors)
        try process.run()
        try input.close()
        try output.close()
        try self.watched.leaveReportsToProcesses()

        // A signal to the group must reach none of the tests' own processes. A run that ended already has no group.
        try #require(getpgid(processID) != getpgrp())
    }

    /// The process ID of `rayo`, which is also its process group's.
    var processID: pid_t { process.processIdentifier }

    /// Waits for the process that the run waits for to start, and returns its ID.
    func waitingProcessID() throws -> pid_t {
        // A run that ended first says why in its errors.
        let started = try watched.processID()
        let reported = try String(contentsOf: errors, encoding: .utf8)
        return try #require(started, "\(reported)")
    }

    /// Waits for `rayo` to end, and returns how it ended.
    func end() -> RunEnd {
        process.waitUntilExit()
        return process.terminationReason == .uncaughtSignal
            ? .signaled(process.terminationStatus) : .exited(process.terminationStatus)
    }

    /// The names of the run's temporary directories that are left, each of which starts with `rayo`'s process ID.
    func temporaryFiles() throws -> [String] {
        try Self.namesInTemporaryDirectory()
            .subtracting(earlierNames)
            .filter { $0.hasPrefix("rayo-\(processID)-") }
    }

    /// The name of each file and directory that is where `rayo` makes its temporary directories.
    private static func namesInTemporaryDirectory() throws -> Set<String> {
        Set(try FileManager.default.contentsOfDirectory(atPath: FileManager.default.temporaryDirectory.path))
    }
}
#endif
