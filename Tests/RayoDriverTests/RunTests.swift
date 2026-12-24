import Foundation
import Testing
import RayoDriver
import RayoLLVMInstall
import RayoRuntime
import ToolStandIn

/// The `rayoc` that the tests that run `rayo` in this process compile with.
private let compiler = builtProduct("rayoc")

// A test reads this code from a run of `rayo` in this process, since Foundation, which runs the built `rayo`, reports
// an exception's code without its two highest bits.
#if os(Windows)
/// The exit code of a program that overflows its stack: Windows raises the exception 0xC00000FD on the guard page.
private let stackOverflowExitCode = Int32(bitPattern: 0xC000_00FD)
#else
/// The exit code a shell reports for a program that overflows its stack: the guard page ends it by SIGSEGV.
private let stackOverflowExitCode = 128 + SIGSEGV
#endif

#if os(Windows)
/// An end that Windows reports as an access violation's, 0xC0000005, and how `rayo` describes it. A stand-in can't
/// raise one, but exiting with its code ends the stand-in the same way as Windows reports it.
private let crash = (
    end: ToolStandIn.End.exit(Int32(bitPattern: 0xC000_0005)),
    description: "crashed with exception 0xC0000005",
)
#else
/// An end by a signal, and how `rayo` describes it.
private let crash = (end: ToolStandIn.End.signal(9), description: "was ended by signal 9")
#endif

/// Compiles `source`, saved as `main.rayo` in a directory of its own, in the build mode `options` name, and runs
/// it, with `rayo run` in that directory. A source that can't be saved is recorded as an issue, and gives exit
/// code -1.
func run(_ source: borrowing String, options: borrowing [String] = []) -> CommandResult {
    do {
        // Save the source in a directory of its own, and run it there.
        return try withTemporaryDirectory { directory in
            _ = try save(source, as: "main.rayo", in: directory)
            return rayo(["run"] + options + ["main.rayo"], in: directory)
        }
    } catch {
        // A test that expects any other result fails too.
        Issue.record(error)
        return CommandResult(exitCode: -1, output: "", errors: "")
    }
}

/// The output of running `body` as `main`'s body, which must not fail.
func output(_ body: borrowing String) -> String {
    // Run it.
    let result = run("func main() {\n\(body)\n}")

    // A run that failed is recorded, and gives what it wrote before that.
    #expect(result.exitCode == 0)
    #expect(result.errors == "")
    return result.output
}

/// A run that panicked: the reason it gave, and the output written before it.
struct Panic: Equatable {
    var reason: String
    var output = ""
}

/// The panic `result` reports in `path`, at any line and column; nil unless the error stream is exactly that one
/// panic's line and the exit code is a panic's.
func panic(in result: borrowing CommandResult, file path: borrowing String = "main.rayo") -> Panic? {
    // Take the line after the file's name.
    let isPanic = result.exitCode == ProgramRuntime.panicExitCode
    guard isPanic, result.errors.hasPrefix(path + ":"), result.errors.hasSuffix("\n") else {
        return nil
    }
    let line = result.errors.dropFirst(path.count + 1).dropLast()

    // It has a line, a column, the word "panic" and the reason.
    let fields = line.split(separator: ":", maxSplits: 3, omittingEmptySubsequences: false)
    guard !line.contains("\n"), fields.count == 4 else {
        return nil
    }
    guard fields[0..<2].allSatisfy(isNumeral), fields[2] == " panic", fields[3].hasPrefix(" ") else {
        return nil
    }
    return Panic(reason: String(fields[3].dropFirst()), output: result.output)
}

private func isNumeral(_ text: borrowing Substring) -> Bool {
    !text.isEmpty && text.allSatisfy { ("0"..."9").contains($0) }
}

/// Runs an empty `main`, linked with `linkTools` in the way `options` name.
private func runEmptyMain(
    options: borrowing [String] = [],
    linkTools: consuming LinkTools,
) async throws -> CommandResult {
    // The one set of tools is all that a link looks in.
    let places = [linkTools]

    // Run the program from a directory of its own.
    return try await withTemporaryDirectory { directory in
        let source = try save("func main() {}", as: "main.rayo", in: directory)
        return await rayoInThisProcess(["run"] + options + [source], compiler: compiler, linkTools: places)
    }
}

/// Runs an empty `main`, linked by `clang` standing in for clang.
private func runEmptyMain(linkedBy clang: consuming ToolStandIn) async throws -> CommandResult {
    try await withTemporaryDirectory { directory in
        let tools = LinkTools(clang: try install(clang, as: "clang", in: directory), lld: LinkTools.installed.lld)
        return try await runEmptyMain(linkTools: tools)
    }
}

/// What `executable` writes to its standard output when run with `arguments`, once it exits with 0.
private func runExecutable(_ executable: borrowing URL, arguments: borrowing [String] = []) throws -> String {
    // Start it with a pipe to write to.
    let process = Process()
    process.executableURL = copy executable
    process.arguments = copy arguments
    let output = Pipe()
    process.standardOutput = output
    try process.run()

    // Read what it writes until it closes the pipe.
    let written = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)

    // It must end well.
    process.waitUntilExit()
    #expect(process.terminationStatus == 0)
    return written
}

/// The environment these tests run in, with `directory` first on its search path.
private func environment(searchingFirst directory: borrowing URL) -> [String: String] {
    // Find what the host calls the search path, and what divides it.
    var environment = ProcessInfo.processInfo.environment
    #if os(Windows)
    // Windows reads an environment variable's name in any case, and its own name for the search path is `Path`.
    let name = environment.keys.first { $0.uppercased() == "PATH" } ?? "Path"
    let separator = ";"
    #else
    let name = "PATH"
    let separator = ":"
    #endif

    // Put the directory before what is there.
    environment[name] = directory.path + separator + environment[name, default: ""]
    return environment
}

/// The symbols `executable` exports, as the LLVM install's tools list them.
private func symbols(exportedBy executable: borrowing URL) throws -> [String] {
    #if os(Windows)
    // An executable's export table lists each symbol it exports by its name.
    return try values(of: "Name", in: executable, listedBy: "--coff-exports")
    #else
    // List the symbols that the executable defines for others.
    let arguments = ["--extern-only", "--defined-only", executable.path]
    let listing = try runExecutable(llvmTool("llvm-nm"), arguments: arguments)

    // Each line ends in a symbol's name.
    return listing
        .split(whereSeparator: \.isNewline)
        .compactMap { $0.split(separator: " ").last.map(String.init) }
    #endif
}

/// The values of each `field` that the LLVM install's `llvm-readobj`, given `option`, lists for `executable`.
private func values(
    of field: borrowing String,
    in executable: borrowing URL,
    listedBy option: borrowing String,
) throws -> [String] {
    // List what the option asks for.
    let listing = try runExecutable(llvmTool("llvm-readobj"), arguments: [copy option, executable.path])

    // Each field is on a line of its own, indented, as its name, `: ` and its value.
    return listing
        .split(whereSeparator: \.isNewline)
        .map { $0.drop { $0 == " " } }
        .filter { $0.hasPrefix(field + ": ") }
        .map { String($0.dropFirst(field.count + 2)) }
}

/// The architecture `llvm-readobj` names for the host's executables.
#if arch(arm64)
private let hostArchitecture = "aarch64"
#elseif arch(x86_64)
private let hostArchitecture = "x86_64"
#endif

/// The LLVM install's tool `name`.
private func llvmTool(_ name: borrowing String) -> URL {
    URL(fileURLWithPath: LLVMInstall.toolDirectory).appendingPathComponent(Executable.fileName(name))
}

struct BuildTests {
    @Test("build writes an executable beside the source, named after it")
    func build() throws {
        try withTemporaryDirectory { directory in
            // Build a program that prints 42.
            _ = try save("func main() { print(42) }", as: "answer.rayo", in: directory)
            #expect(rayo(["build", "answer.rayo"], in: directory) == CommandResult(exitCode: 0, output: "", errors: ""))

            // The executable does what the program says.
            #expect(try runExecutable(directory.appendingPathComponent(Executable.fileName("answer"))) == "42\n")
        }
    }

    @Test("build needs a name before '.rayo', so the executable can't replace the source", arguments: [
        ("answer", "'answer' doesn't end in '.rayo'"),
        ("dir/.rayo", "'dir/.rayo' has no name before '.rayo'"),
        ("dir/..rayo", "'dir/..rayo' has no name before '.rayo'"),
        ("dir/...rayo", "'dir/...rayo' has no name before '.rayo'"),
    ])
    func nameRequired(path: borrowing String, message: borrowing String) async {
        // No file exists at the path, so a check that let the path through would fail without writing anything.
        #expect(await rayoInThisProcess(["build", copy path], compiler: compiler) ==
            CommandResult(exitCode: 1, output: "", errors: "rayo: \(message)\n"))
    }

    @Test("build and run need the clang of the LLVM install, and a directory named clang isn't one")
    func clangMissing() async throws {
        try await withTemporaryDirectory { directory in
            // Make a directory named like the tool.
            let decoy = directory.appendingPathComponent("clang")
            try FileManager.default.createDirectory(at: decoy, withIntermediateDirectories: true)

            // Neither it nor a path that holds nothing links.
            for clang in [directory.appendingPathComponent("nonexistent"), decoy] {
                let tools = LinkTools(clang: clang, lld: LinkTools.installed.lld)
                #expect(try await runEmptyMain(linkTools: tools) ==
                    CommandResult(exitCode: 1, output: "", errors: "rayo: can't find clang at '\(clang.path)'\n"))
            }
        }
    }

    @Test(arguments: ["\n", "\r\n"])
    func `a clang that fails has its errors reported, with one newline at their end`(
        newline: borrowing String,
    ) async throws {
        let clang = ToolStandIn([.write("clang: something broke" + newline)], then: .exit(1))
        #expect(try await runEmptyMain(linkedBy: clang) ==
            CommandResult(exitCode: 1, output: "", errors: "rayo: clang failed:\nclang: something broke\n"))
    }

    @Test func `a clang that fails without writing anything is reported as failed`() async throws {
        #expect(try await runEmptyMain(linkedBy: ToolStandIn([], then: .exit(1))) ==
            CommandResult(exitCode: 1, output: "", errors: "rayo: clang failed\n"))
    }

    @Test func `a clang that fails has its errors reported with each byte that isn't UTF-8 replaced`() async throws {
        let written = Array("clang: can't open 'caf".utf8) + [0xE9] + Array("'\n".utf8)
        #expect(try await runEmptyMain(linkedBy: ToolStandIn([.writeBytes(written)], then: .exit(1))) ==
            CommandResult(exitCode: 1, output: "", errors: "rayo: clang failed:\nclang: can't open 'caf\u{FFFD}'\n"))
    }

    @Test func `a clang that writes a byte that isn't UTF-8 and succeeds links the program`() async throws {
        let clang = ToolStandIn([.writeBytes([0xE9])], then: .handOff(toToolAt: LinkTools.installed.clang))
        #expect(try await runEmptyMain(linkedBy: clang) == CommandResult(exitCode: 0, output: "", errors: ""))
    }

    @Test(arguments: [
        ("", "rayo: clang \(crash.description)\n"),
        ("clang: started\n", "rayo: clang \(crash.description):\nclang: started\n"),
    ])
    func `a clang that doesn't exit on its own is reported with how it ended`(
        written: borrowing String,
        errors: borrowing String,
    ) async throws {
        #expect(try await runEmptyMain(linkedBy: ToolStandIn([.write(copy written)], then: crash.end)) ==
            CommandResult(exitCode: 1, output: "", errors: copy errors))
    }

    @Test("rayoc compiles the program itself, and clang only links it")
    func clangOnlyLinks() async throws {
        try await withTemporaryDirectory { directory in
            // Install a clang that hands what it is given to the installed one, unless clang would compile it.
            let standIn = ToolStandIn(
                [.refuseArguments(endingIn: [".ll", ".bc", ".c", ".s"])],
                then: .handOff(toToolAt: LinkTools.installed.clang),
            )
            let clang = try install(standIn, as: "clang", in: directory)
            let tools = LinkTools(clang: clang, lld: LinkTools.installed.lld)

            // A program linked by it runs.
            let source = try save("func main() { print(42) }", as: "main.rayo", in: directory)
            let result = await rayoInThisProcess(["run", source], compiler: compiler, linkTools: [tools])
            #expect(result == CommandResult(exitCode: 0, output: "42\n", errors: ""))
        }
    }

    @Test("""
        each linker links an executable for the host's architecture that runs, and LLD links unless the platform's \
        linker is asked for
        """,
          arguments: [(["--linker=lld"], true), (["--linker=platform"], false), ([], true)])
    func linkers(options: borrowing [String], linksWithLLD: consuming Bool) async throws {
        try await withTemporaryDirectory { directory in
            // Make an LLD that records that it ran, and hands what it is given to the installed one.
            let ran = directory.appendingPathComponent("lld-ran")
            let standIn = ToolStandIn([.touch(ran)], then: .handOff(toToolAt: LinkTools.installed.lld))

            // clang on Windows finds LLD by its name, `lld-link`, in the directory `rayo` names.
            #if os(Windows)
            let lld = try install(standIn, as: "lld-link", in: directory)
            #else
            let lld = try install(standIn, as: "lld", in: directory)
            #endif

            // Build with it.
            let source = try save("func main() { print(42) }", as: "answer.rayo", in: directory)
            let tools = LinkTools(clang: LinkTools.installed.clang, lld: lld)
            let result = await rayoInThisProcess(["build"] + options + [source], compiler: compiler, linkTools: [tools])
            #expect(result == CommandResult(exitCode: 0, output: "", errors: ""))

            // The executable runs on this host.
            let executable = directory.appendingPathComponent(Executable.fileName("answer"))
            #expect(try values(of: "Arch", in: executable, listedBy: "--file-headers") == [hostArchitecture])
            #expect(try runExecutable(executable) == "42\n")

            // LLD ran only where it was to link.
            #expect(FileManager.default.fileExists(atPath: ran.path) == linksWithLLD)
        }
    }

    @Test("linking with LLD needs the LLD of the LLVM install, and the platform's linker doesn't")
    func lldMissing() async throws {
        // The closure throws and awaits only from inside `#expect`, which its type isn't inferred from.
        try await withTemporaryDirectory { directory async throws in
            // Name an LLD that isn't there.
            let lld = directory
                .appendingPathComponent("nonexistent", isDirectory: true)
                .appendingPathComponent(Executable.fileName("lld"))
            let tools = LinkTools(clang: LinkTools.installed.clang, lld: lld)

            // A link that needs it says how to go on.
            let errors = """
                rayo: can't find LLD at '\(lld.path)': install LLD 23, run 'swift package purge-cache' and \
                build rayo again, or link with --linker=platform

                """
            #expect(try await runEmptyMain(linkTools: tools) == CommandResult(exitCode: 1, output: "", errors: errors))

            // The platform's linker does without it.
            #expect(try await runEmptyMain(options: ["--linker=platform"], linkTools: tools) ==
                CommandResult(exitCode: 0, output: "", errors: ""))
        }
    }

    @Test("the platform's linker is the platform's, not a linker of its name first on the search path")
    func platformLinkerIgnoresSearchPath() async throws {
        try await withTemporaryDirectory { directory in
            // Install a linker of the platform's name that records that it ran, and fails.
            #if os(Windows)
            let name = "link"
            #else
            let name = "ld"
            #endif
            let ran = directory.appendingPathComponent("linker-ran")
            _ = try install(ToolStandIn([.touch(ran)], then: .exit(1)), as: name, in: directory)

            // Run a program with it first on the search path.
            let source = try save("func main() { print(42) }", as: "main.rayo", in: directory)
            let result = await rayoInThisProcess(
                ["run", "--linker=platform", source],
                compiler: compiler,
                environment: environment(searchingFirst: directory),
            )

            // Another linker linked the program.
            #expect(result == CommandResult(exitCode: 0, output: "42\n", errors: ""))
            #expect(!FileManager.default.fileExists(atPath: ran.path))
        }
    }

    @Test(
        "an executable exports nothing of the program or the runtime, and on macOS and Linux exports the C entry point")
    func exportedSymbols() throws {
        try withTemporaryDirectory { directory in
            // Build an empty program.
            _ = try save("func main() {}", as: "empty.rayo", in: directory)
            #expect(rayo(["build", "empty.rayo"], in: directory) == CommandResult(exitCode: 0, output: "", errors: ""))

            // It exports nothing of Rayo's.
            let exported = try symbols(exportedBy: directory.appendingPathComponent(Executable.fileName("empty")))
            #expect(exported.filter { $0.contains("rayo.") } == [])

            #if os(Windows)
            // A Windows executable exports only the functions marked for export, and the C entry point is none.
            #expect(exported == [])
            #else
            // The C entry point is there for the system to find.
            #expect(exported.contains { $0 == "main" || $0 == "_main" })
            #endif
        }
    }

    #if os(Windows)
    @Test("on Windows each linker links an executable whose main thread reserves a stack of 16 MiB",
          arguments: [["--linker=lld"], ["--linker=platform"]])
    func stackReserve(options: borrowing [String]) throws {
        try withTemporaryDirectory { directory in
            // Build an empty program.
            _ = try save("func main() {}", as: "empty.rayo", in: directory)
            #expect(rayo(["build"] + options + ["empty.rayo"], in: directory) ==
                CommandResult(exitCode: 0, output: "", errors: ""))

            // Its headers give the stack.
            let executable = directory.appendingPathComponent(Executable.fileName("empty"))
            #expect(try values(of: "SizeOfStackReserve", in: executable, listedBy: "--file-headers") == ["16777216"])
        }
    }
    #endif

    @Test("build builds in the mode it names")
    func buildMode() throws {
        try withTemporaryDirectory { directory in
            // Build a program that overflows, in debug mode.
            _ = try save("func main() { print(9223372036854775807 + 1) }", as: "overflow.rayo", in: directory)
            #expect(rayo(["build", "--debug", "overflow.rayo"], in: directory) ==
                CommandResult(exitCode: 0, output: "", errors: ""))

            // Run it to its end, and read what it reports.
            let executable = Process()
            executable.executableURL = directory.appendingPathComponent(Executable.fileName("overflow"))
            let errors = Pipe()
            executable.standardError = errors
            try executable.run()
            executable.waitUntilExit()
            let reported = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)

            // Only a debug build panics there.
            let result = CommandResult(exitCode: executable.terminationStatus, output: "", errors: reported)
            #expect(panic(in: result, file: "overflow.rayo") == Panic(reason: "integer overflow"))
        }
    }

    // Windows ends a process by an exception, not a signal.
    #if os(Windows)
    @Test("a run that an exception ends ends with the exception's code")
    func exception() async throws {
        try await withTemporaryDirectory { directory in
            // Save a program that recurses with no end.
            let program = """
                func main() { print(deeper(0)) }
                func deeper(_ n: Int) -> Int { deeper(n + 1) + 1 }
                """
            let source = try save(program, as: "main.rayo", in: directory)

            // It overflows the stack, which Windows reports as the exception 0xC00000FD.
            let result = await rayoInThisProcess(["run", "--debug", source], compiler: compiler)
            #expect(result == CommandResult(exitCode: stackOverflowExitCode, output: "", errors: ""))
        }
    }
    #endif

    @Test(.timeLimit(.minutes(1)), arguments: [["--debug"], ["--release"]])
    func `an array larger than the stack ends the run on the stack's guard page`(
        mode: borrowing [String],
    ) async throws {
        // The array takes 32 MB, more than the main thread's stack on any host, and `main` reads every element, so
        // optimising keeps the array in its frame. Unless each page of the frame is touched in turn from the top, the
        // frame can skip past the guard page below the stack, and the program write into whatever lies there.
        let source = """
            func main() {
                let a: [4000000 of Int] = .init(repeating: 1)
                var sum = 0
                var i: UInt = 0
                while i < a.count {
                    sum += a[i]
                    i += 1
                }
                print(sum)
            }
            """

        // The program ends where the stack does.
        try await withTemporaryDirectory { directory in
            let path = try save(source, as: "main.rayo", in: directory)
            #expect(await rayoInThisProcess(["run"] + mode + [path], compiler: compiler) ==
                CommandResult(exitCode: stackOverflowExitCode, output: "", errors: ""))
        }
    }

    @Test("build and run take a source whose path has spaces, and build writes the executable beside it")
    func pathWithSpaces() throws {
        try withTemporaryDirectory { directory in
            // Save a program under a name with a space, in a folder with one.
            let folder = directory.appendingPathComponent("a folder", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            _ = try save("func main() { print(42) }", as: "the answer.rayo", in: folder)

            // Run it.
            #expect(rayo(["run", "a folder/the answer.rayo"], in: directory) ==
                CommandResult(exitCode: 0, output: "42\n", errors: ""))

            // Build it, and run the executable.
            #expect(rayo(["build", "a folder/the answer.rayo"], in: directory) ==
                CommandResult(exitCode: 0, output: "", errors: ""))
            #expect(try runExecutable(folder.appendingPathComponent(Executable.fileName("the answer"))) == "42\n")
        }
    }

    #if !os(Windows)
    @Test func `a program gets no file that rayo has open but its standard streams`() throws {
        try withTemporaryDirectory { directory in
            // Save a program that asks for the flags of descriptor 9, which gives -1 where it holds no file.
            let source = """
                extern(c) func fcntl(_ file: CInt, _ command: CInt) -> CInt
                func main() { print(Int(unsafe fcntl(9, \(F_GETFD)))) }
                """
            _ = try save(source, as: "main.rayo", in: directory)

            // Start `rayo` from a shell that opens a file there, which `rayo` inherits.
            let run = rayo(
                ["-c", "exec 9</dev/null; exec \"$0\" run main.rayo", builtProduct("rayo").path],
                in: directory,
                running: URL(fileURLWithPath: "/bin/sh"),
            )
            #expect(run == CommandResult(exitCode: 0, output: "-1\n", errors: ""))
        }
    }

    @Test(arguments: [
        ("extern(c) func exit(_ code: CInt)\nfunc main() { unsafe exit(7) }", 7),
        ("func main() { missing() }", 1),
    ])
    func `a rayo started to ignore SIGCHLD still tells how what it runs ended`(
        source: String,
        exitCode: Int32,
    ) throws {
        try withTemporaryDirectory { directory in
            // Start `rayo` from a shell that ignores the signal. Linux has `rayo` inherit that, and macOS doesn't.
            _ = try save(source, as: "main.rayo", in: directory)
            let run = rayo(
                ["-c", "trap '' \(SIGCHLD); exec \"$0\" run main.rayo", builtProduct("rayo").path],
                in: directory,
                running: URL(fileURLWithPath: "/bin/sh"),
            )

            // The exit code is the program's, or that of the `rayoc` that didn't compile it.
            #expect(run.exitCode == exitCode)
        }
    }
    #endif
}

struct IntegerTests {
    @Test func `the output a program printed before it panics comes out before the panic`() {
        let source = "func main() {\n    print(1)\n    print(9223372036854775807 + 1)\n}"
        #expect(panic(in: run(source, options: ["--debug"])) == Panic(reason: "integer overflow", output: "1\n"))
    }

    @Test func `a build that names no mode is a release build, where overflow wraps`() {
        #expect(run("func main() { print(9223372036854775807 + 1) }") ==
            CommandResult(exitCode: 0, output: "-9223372036854775808\n", errors: ""))
    }
}
