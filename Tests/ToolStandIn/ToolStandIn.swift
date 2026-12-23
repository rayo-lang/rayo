import Foundation
#if os(Windows)
import WinSDK
#endif

/// What the `tool-stand-in` executable does when a test has it stand in for a tool `rayo` runs, such as clang, a
/// linker or `rayoc`: a few steps, then an end.
public struct ToolStandIn: Codable {
    /// A thing the stand-in does before it ends.
    public enum Step: Codable {
        /// Writes the text to standard error.
        case write(String)
        /// Writes the bytes, which may not be UTF-8, to standard error.
        case writeBytes([UInt8])
        /// Makes an empty file at the URL.
        case touch(URL)
        /// Fails, writing why, when one of the stand-in's arguments ends in one of the suffixes.
        case refuseArguments(endingIn: [String])
        /// Fails, writing why, unless its standard input is open and holds nothing, as the null device does.
        case requireEmptyStandardInput
    }

    /// How the stand-in ends, once its steps are done.
    public enum End: Codable, Sendable {
        /// Exits with the code.
        case exit(Int32)
        /// Runs the tool at the URL with the stand-in's own arguments, and ends as that tool ends.
        case handOff(toToolAt: URL)
        /// Ends by the signal.
        case signal(Int32)
        #if !os(Windows)
        /// Becomes a shell that runs the script.
        case runScript(String)
        #endif
        #if os(Windows)
        /// Raises Ctrl-C on its console, which ends it, and every other process there that doesn't handle Ctrl-C.
        case interruptConsole
        #endif
    }

    public let steps: [Step]
    public let end: End

    public init(_ steps: [Step], then end: End) {
        self.steps = steps
        self.end = end
    }

    /// Makes the file at `url` run the `tool-stand-in` executable at `executable` as this stand-in.
    public func install(at url: URL, running executable: URL) throws {
        try JSONEncoder().encode(self).write(to: Self.descriptionFile(of: url.path))

        #if os(Windows)
        // Windows makes links only for administrators and in developer mode. A copy is safe there: a process started
        // meanwhile inherits only the handles marked for it, so none holds the copy open for writing.
        try FileManager.default.copyItem(at: executable, to: url)
        #else
        // A link, unlike a copy, is never a file open for writing that a process started meanwhile could hold
        // open, which would keep it from running.
        try FileManager.default.createSymbolicLink(at: url, withDestinationURL: executable)
        #endif
    }

    /// Reads the stand-in installed at `path`.
    public static func installed(at path: String) throws -> ToolStandIn {
        try JSONDecoder().decode(ToolStandIn.self, from: Data(contentsOf: descriptionFile(of: path)))
    }

    /// Does the steps, as the stand-in installed at `path`, with `arguments`, the arguments it was run with, and
    /// ends as `end` says.
    public func run(as path: String, arguments: [String]) -> Never {
        // Do each step in order; one that fails ends the run there.
        for step in steps {
            Self.perform(step, as: path, arguments: arguments)
        }

        // End as a test asked.
        finish(as: path, arguments: arguments)
    }

    /// Does `step`, as the stand-in installed at `path` run with `arguments`.
    private static func perform(_ step: Step, as path: String, arguments: [String]) {
        switch step {
        // The text goes out at once, before anything that follows it.
        case .write(let text):
            FileHandle.standardError.write(Data(text.utf8))
        // The bytes go out as they are.
        case .writeBytes(let bytes):
            FileHandle.standardError.write(Data(bytes))
        // The file shows that the stand-in ran.
        case .touch(let url):
            makeEmptyFile(at: url, as: path)
        // An argument the tool wasn't meant to be given fails the run, and says which.
        case .refuseArguments(let suffixes):
            if let refused = firstArgument(of: arguments, endingIn: suffixes) {
                fail(as: path, "given '\(refused)'")
            }
        // A standard input that can't be read, or that holds something, fails the run, and says which.
        case .requireEmptyStandardInput:
            if let problem = standardInputProblem() {
                fail(as: path, problem)
            }
        }
    }

    /// Ends the stand-in installed at `path` as `end` says, handing `arguments` on to a tool that `end` names.
    private func finish(as path: String, arguments: [String]) -> Never {
        switch end {
        // The code is the stand-in's own.
        case .exit(let code):
            Foundation.exit(code)
        // The tool ends the stand-in as it ends.
        case .handOff(let tool):
            Self.handOff(to: tool, as: path, arguments: arguments)
        // The signal is the stand-in's own.
        case .signal(let signal):
            Self.end(by: signal)
        #if !os(Windows)
        // The shell takes the stand-in's place, so it has the stand-in's process ID and process group.
        case .runScript(let script):
            let arguments = ["sh", "-c", script].map { strdup($0) } + [nil]
            execv("/bin/sh", arguments)
            Self.fail(as: path, "can't run a shell: error \(errno)", exitCode: 127)
        #endif
        #if os(Windows)
        // Ctrl-C ends the stand-in on a thread of its own, even where the process that started it ignored Ctrl-C and
        // so had it ignore Ctrl-C too. A stand-in that Ctrl-C hasn't ended within a minute fails the run.
        case .interruptConsole:
            SetConsoleCtrlHandler(nil, false)
            GenerateConsoleCtrlEvent(DWORD(CTRL_C_EVENT), 0)
            Sleep(60_000)
            Foundation.exit(1)
        #endif
        }
    }

    /// Runs `tool` with `arguments` on the stand-in's own standard input, output and error, and ends the stand-in
    /// installed at `path` as the tool ends.
    private static func handOff(to tool: URL, as path: String, arguments: [String]) -> Never {
        // Start the tool; one that can't start ends the stand-in as a shell ends a command it can't run.
        let process = Process()
        process.executableURL = tool
        process.arguments = arguments
        do {
            try process.run()
        } catch {
            fail(as: path, "can't run '\(tool.path)': \(error)", exitCode: 127)
        }

        // Wait for the tool, and end as it ended: by the signal that ended it, or with its exit code.
        process.waitUntilExit()
        if process.terminationReason == .uncaughtSignal {
            end(by: process.terminationStatus)
        }
        Foundation.exit(process.terminationStatus)
    }

    /// Makes an empty file at `url`, for the stand-in installed at `path`, which fails where it can't.
    private static func makeEmptyFile(at url: URL, as path: String) {
        // `FileManager.createFile` renames a temporary file into place, and returns false unreported where Windows
        // refuses the rename, so the file is written in place.
        do {
            try Data().write(to: url)
        } catch {
            fail(as: path, "can't write '\(url.path)': \(error)")
        }
    }

    /// Ends the stand-in installed at `path` with `exitCode`, once it has written `problem` to standard error.
    private static func fail(as path: String, _ problem: String, exitCode: Int32 = 1) -> Never {
        FileHandle.standardError.write(Data("\(path): \(problem)\n".utf8))
        Foundation.exit(exitCode)
    }

    /// Ends the process by `signal`; a signal that the process handles, and so doesn't end it, ends it with 128 plus
    /// the signal, as a shell reports one that did.
    private static func end(by signal: Int32) -> Never {
        raise(signal)
        Foundation.exit(128 + signal)
    }

    /// The first of `arguments` that ends in one of `suffixes`, or nil where none does.
    private static func firstArgument(of arguments: [String], endingIn suffixes: [String]) -> String? {
        arguments.first { argument in suffixes.contains { argument.hasSuffix($0) } }
    }

    /// What keeps the standard input from being open and empty, or nil where it is both.
    private static func standardInputProblem() -> String? {
        do {
            let read = try FileHandle.standardInput.readToEnd() ?? Data()
            return read.isEmpty ? nil : "standard input holds \(read.count) bytes"
        } catch {
            return "can't read standard input: \(error)"
        }
    }

    /// The file that describes the stand-in installed at `path`.
    private static func descriptionFile(of path: String) -> URL {
        URL(fileURLWithPath: path + ".stand-in.json")
    }
}
