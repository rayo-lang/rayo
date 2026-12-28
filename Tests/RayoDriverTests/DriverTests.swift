import Foundation
import Testing
import RayoDriver
import RayoLLVMInstall
import ToolStandIn

/// A `rayoc` that no file is: the commands that stop before they compile never run it, and the others fail without it.
private let noCompiler = URL(fileURLWithPath: "/nonexistent/rayoc")

/// What `rayo build` and `rayo run` give for `lib.rayo`, a file without `main`.
private let libraryRejected = CommandResult(
    exitCode: 1,
    output: "",
    errors: """
        lib.rayo:1:1: error[E0201]: the module has no 'main' function, so it can't be built into an \
        executable or run

        """,
)

/// Installs a `rayoc` in `directory` that writes "rayoc: a note" to its standard error, then compiles as the built
/// `rayoc` does, and returns it.
private func notingCompiler(in directory: borrowing URL) throws -> URL {
    let standIn = ToolStandIn([.write("rayoc: a note\n")], then: .handOff(toToolAt: builtProduct("rayoc")))
    return try install(standIn, as: "rayoc", in: directory)
}

/// Runs `command` on an empty program with a `rayoc` that writes "rayoc: started" to its standard error and then ends
/// as `end` says.
private func result(
    of command: borrowing String,
    withCompilerEndingAs end: borrowing ToolStandIn.End,
) async throws -> CommandResult {
    // Describe the `rayoc`.
    let standIn = ToolStandIn([.write("rayoc: started\n")], then: copy end)

    // Run the command where the program and its `rayoc` are.
    return try await withTemporaryDirectory { directory in
        let source = try save("func main() {}", as: "main.rayo", in: directory)
        let compiler = try install(standIn, as: "rayoc", in: directory)
        return await rayoInThisProcess([copy command, source], compiler: compiler)
    }
}

struct DriverTests {
    @Test(arguments: [[], ["check"], ["build"], ["run"]])
    func `help describes only options available to the command`(command: borrowing [String]) async {
        // Ask for the help, which goes to standard output and ends its last line.
        let result = await rayoInThisProcess(command + ["--help"], compiler: noCompiler)
        #expect(result.exitCode == 0)
        #expect(result.errors.isEmpty)
        #expect(result.output.contains("USAGE: rayo"))
        #expect(result.output.hasSuffix("\n"))
        #expect(!result.output.hasSuffix("\n\n"))

        // The help of `rayo` itself names the commands.
        guard !command.isEmpty else {
            for name in ["check", "build", "run"] {
                #expect(result.output.contains(name))
            }
            return
        }

        // A command's help names its file, and the options of a build where it builds.
        #expect(result.output.contains("<file>"))
        for flag in ["--debug", "--release", "--linker"] {
            #expect(result.output.contains(flag) == (command != ["check"]))
        }
    }

    @Test("wrong arguments print the usage", arguments: [
        ["run", "--debug", "--debug", "a.rayo"], ["--debug", "run", "a.rayo"],
        ["build", "--linker=lld", "--linker=lld", "a.rayo"],
        [], ["check"], ["check", "a.rayo", "b.rayo"], ["parse", "a.rayo"], ["link", "a.rayo"], ["build"],
        ["run", "a.rayo", "b.rayo"],
        ["check", "--debug", "a.rayo"], ["run", "--fast", "a.rayo"],
        ["build", "--debug", "--release", "a.rayo"],
        ["check", "--linker=lld", "a.rayo"], ["build", "--linker=lld", "--linker=platform", "a.rayo"],
        ["run", "--linker", "a.rayo"],
        ["run", "--linker=bogus"], ["run", "--linker=lld"], ["run", "--linker"], ["run", "--debug"],
        ["build", "--release"], ["check", "--debug"], ["--check", "a.rayo"], ["-o", "a.o", "a.rayo"],
        ["check", "--warnings-as-errors", "a.rayo"], ["build", "--warnings-as-errors", "a.rayo"],
        ["run", "--warnings-as-errors", "a.rayo"],
        ["check", "a.rayo", "--relase"], ["run", "a.rayo", "--relase"], ["check", "--relase"],
    ])
    func usage(arguments: consuming [String]) async {
        // Run the arguments.
        let result = await rayoInThisProcess(arguments, compiler: noCompiler)

        // The usage goes to standard error, after what is wrong.
        #expect(result.exitCode == 2)
        #expect(result.output == "")
        #expect(result.errors.contains("Error:"))
        #expect(result.errors.contains("Usage: rayo"))
    }

    @Test("a linker rayo doesn't know is rejected", arguments: ["gold", "", "LLD"])
    func unknownLinker(name: borrowing String) async {
        // Ask for the linker.
        let result = await rayoInThisProcess(["build", "--linker=\(name)", "a.rayo"], compiler: noCompiler)
        #expect(result.exitCode == 2)
        #expect(result.errors.contains("--linker"))

        // The error for a name that isn't empty repeats it, and lists the linkers there are.
        if !name.isEmpty {
            #expect(result.errors.contains(name))
            #expect(result.errors.contains("lld"))
            #expect(result.errors.contains("platform"))
            #expect(result.errors.contains("Usage: rayo build"))
        }
    }

    @Test("a command that has to compile fails without its rayoc", arguments: ["check", "build", "run"])
    func compilerMissing(command: borrowing String) async {
        #expect(await rayoInThisProcess([copy command, "a.rayo"], compiler: noCompiler) ==
            CommandResult(exitCode: 1, output: "", errors: "rayo: can't find rayoc at '\(noCompiler.path)'\n"))
    }

    #if !os(Windows)
    @Test func `a rayoc that can't start is reported with its path and the reason`() async throws {
        try await withTemporaryDirectory { directory in
            // Write a script whose interpreter is missing.
            let script = directory.appendingPathComponent("script")
            try Data("#!/no/such/interpreter\n".utf8).write(to: script)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)

            // Copy it to where the compiler goes. Linux wouldn't run the script itself while a process that another
            // test started holds it open for writing.
            let compiler = directory.appendingPathComponent("rayoc")
            try copyExecutable(script, to: compiler)

            // The system says that there is no such file, though the script itself is there.
            #expect(await rayoInThisProcess(["check", "a.rayo"], compiler: compiler) == CommandResult(
                exitCode: 1,
                output: "",
                errors: "rayo: can't start '\(compiler.path)': No such file or directory\n",
            ))
        }
    }
    #endif

    @Test(arguments: [
        ("func main() {}", CommandResult(exitCode: 0, output: "", errors: "")),
        ("func f() {\n    let = 1\n}", CommandResult(
            exitCode: 1,
            output: "",
            errors: "main.rayo:2:9: error[E0113]: expected the local's name, found '='\n",
        )),
    ])
    func `check ends as rayoc's check of the file ends, with rayoc's errors`(
        source: borrowing String,
        expected: borrowing CommandResult,
    ) throws {
        try withTemporaryDirectory { directory in
            try Data(source.utf8).write(to: directory.appendingPathComponent("main.rayo"))
            #expect(rayo(["check", "main.rayo"], in: directory) == copy expected)
        }
    }

    @Test(arguments: [("check", ""), ("build", ""), ("run", "1\n")])
    func `what rayoc writes to its standard error comes first in what the command writes, when rayoc compiles the file`(
        command: borrowing String,
        output: borrowing String,
    ) async throws {
        try await withTemporaryDirectory { directory in
            // Compile with a `rayoc` that writes a note first.
            let source = try save("func main() { print(1) }", as: "main.rayo", in: directory)
            let compiler = try notingCompiler(in: directory)

            // The note is all that standard error gets.
            #expect(await rayoInThisProcess([copy command, source], compiler: compiler) ==
                CommandResult(exitCode: 0, output: copy output, errors: "rayoc: a note\n"))
        }
    }

    @Test(arguments: ["build", "run"])
    func `what rayoc writes to its standard error comes before why the command stopped after it compiled`(
        command: borrowing String,
    ) async throws {
        try await withTemporaryDirectory { directory in
            // Compile with a `rayoc` that writes a note first, and link with a clang that isn't there.
            let source = try save("func main() {}", as: "main.rayo", in: directory)
            let compiler = try notingCompiler(in: directory)
            let clang = directory.appendingPathComponent("nonexistent")
            let linkTools = LinkTools(clang: clang, lld: LinkTools.installed.lld)

            // The note comes before the missing clang.
            let result = await rayoInThisProcess(
                [copy command, source],
                compiler: compiler,
                linkTools: [linkTools],
            )
            #expect(result == CommandResult(
                exitCode: 1,
                output: "",
                errors: "rayoc: a note\nrayo: can't find clang at '\(clang.path)'\n",
            ))
        }
    }

    // Windows ends a process by an exception, not a signal.
    #if os(Windows)
    @Test(arguments: ["check", "build", "run"])
    func `a rayoc that an exception ends fails the command with the exception's code, and says which it was`(
        command: borrowing String,
    ) async throws {
        // A stand-in can't raise an access violation, but exiting with its code, 0xC0000005, ends it the same way as
        // Windows reports it.
        let accessViolation = Int32(bitPattern: 0xC000_0005)
        let ended = try await result(of: command, withCompilerEndingAs: .exit(accessViolation))

        // The command says what `rayoc` couldn't.
        let expected = CommandResult(
            exitCode: accessViolation,
            output: "",
            errors: "rayoc: started\nrayo: rayoc crashed with exception 0xC0000005\n",
        )
        #expect(ended == expected)
    }

    @Test(arguments: ["check", "build", "run"])
    func `a rayoc that exits with a negative code fails the command with that code, as an exit and not a crash`(
        command: borrowing String,
    ) async throws {
        let ended = try await result(of: command, withCompilerEndingAs: .exit(-1))
        #expect(ended == CommandResult(exitCode: -1, output: "", errors: "rayoc: started\n"))
    }

    @Test(arguments: ["check", "build", "run"])
    func `a rayoc that Ctrl-C ends fails the command with Ctrl-C's code, and says it was interrupted`(
        command: borrowing String,
    ) async throws {
        // Windows ends a process by Ctrl-C with the exit code 0xC000013A, which exiting with it gives as well.
        let interrupted = Int32(bitPattern: 0xC000_013A)
        let ended = try await result(of: command, withCompilerEndingAs: .exit(interrupted))

        // The command says what `rayoc` couldn't.
        let expected = CommandResult(
            exitCode: interrupted,
            output: "",
            errors: "rayoc: started\nrayo: rayoc was interrupted\n",
        )
        #expect(ended == expected)
    }

    @Test func `Ctrl-C ends the rayoc that rayo runs and not rayo, which removes its temporary files`() throws {
        try withTemporaryDirectory { directory in
            // Compile with a `rayoc` that raises Ctrl-C.
            _ = try save("func main() {}", as: "main.rayo", in: directory)
            let compiler = try install(ToolStandIn([], then: .interruptConsole), as: "rayoc", in: directory)

            // `rayo` keeps its temporary files where TMP names, and compiles with the `rayoc` that RAYOC names.
            let temporary = directory.appendingPathComponent("temporary", isDirectory: true)
            try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
            let environment = ProcessInfo.processInfo.environment
                .setting("TMP", to: temporary.path)
                .setting("TEMP", to: temporary.path)
                .setting("RAYOC", to: compiler.path)

            // The run ends with the code Windows gives a process that Ctrl-C ends.
            let exitCode = try rayoOnConsoleOfItsOwn(["run", "main.rayo"], in: directory, environment: environment)
            #expect(exitCode == 0xC000_013A)
            #expect(try FileManager.default.contentsOfDirectory(atPath: temporary.path) == [])
        }
    }

    @Test func `Ctrl-C while clang links ends rayo, which removes its temporary files`() throws {
        try withTemporaryDirectory { directory in
            // Put a clang beside a `rayo`, which raises Ctrl-C.
            let bin = directory.appendingPathComponent("toolchain", isDirectory: true)
            let rayo = try copyRayo(into: bin)
            _ = try install(ToolStandIn([], then: .interruptConsole), as: "clang", in: bin)

            // `rayo` keeps its temporary files where TMP names, and compiles with the `rayoc` that RAYOC names.
            let temporary = directory.appendingPathComponent("temporary", isDirectory: true)
            try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
            let environment = ProcessInfo.processInfo.environment
                .setting("TMP", to: temporary.path)
                .setting("TEMP", to: temporary.path)
                .setting("RAYOC", to: builtProduct("rayoc").path)

            // The run ends with the code Windows gives a process that Ctrl-C ends.
            _ = try save("func main() {}", as: "main.rayo", in: directory)
            let exitCode = try rayoOnConsoleOfItsOwn(
                ["run", "main.rayo"],
                in: directory,
                environment: environment,
                running: rayo,
            )
            #expect(exitCode == 0xC000_013A)
            #expect(try FileManager.default.contentsOfDirectory(atPath: temporary.path) == [])
        }
    }
    #else
    @Test(arguments: ["check", "build", "run"])
    func `a rayoc that a signal ends fails the command, as a shell reports it, with how rayoc ended`(
        command: borrowing String,
    ) async throws {
        let ended = try await result(of: command, withCompilerEndingAs: .signal(9))
        #expect(ended == CommandResult(
            exitCode: 128 + 9,
            output: "",
            errors: "rayoc: started\nrayo: rayoc was ended by signal 9\n",
        ))
    }
    #endif

    @Test func `clang reads nothing of the command's standard input, which the program it links reads`() async throws {
        try await withTemporaryDirectory { directory in
            // Link with a clang that fails where it reads anything.
            let standIn = ToolStandIn(
                [.requireEmptyStandardInput],
                then: .handOff(toToolAt: LinkTools.installed.clang),
            )
            let clang = try install(standIn, as: "clang", in: directory)

            // Save a program that prints the first byte it reads.
            let program = """
                extern(c) func getchar() -> CInt
                func main() { print(Int(unsafe getchar())) }
                """
            let source = try save(program, as: "main.rayo", in: directory)

            // Run it on a file that starts with an A.
            let input = try save("A", as: "input", in: directory)
            let result = await rayoInThisProcess(
                ["run", source],
                compiler: builtProduct("rayoc"),
                input: try FileHandle(forReadingFrom: URL(fileURLWithPath: input)),
                linkTools: [LinkTools(clang: clang, lld: LinkTools.installed.lld)],
            )
            #expect(result == CommandResult(exitCode: 0, output: "65\n", errors: ""))
        }
    }

    @Test func `each tool that rayo runs reads the null device in place of a standard input rayo lacks`() throws {
        try withTemporaryDirectory { directory in
            // A copy of `rayo` builds with the `rayoc` and clang beside it, which each read their standard input to
            // its end before they hand on to the real tool. A build runs `rayoc` first and clang after it.
            let bin = directory.appendingPathComponent("toolchain", isDirectory: true)
            let rayo = try copyRayo(into: bin)
            for (name, tool) in [("rayoc", builtProduct("rayoc")), ("clang", LinkTools.installed.clang)] {
                let standIn = ToolStandIn([.requireEmptyStandardInput], then: .handOff(toToolAt: tool))
                _ = try install(standIn, as: name, in: bin)
            }
            _ = try save("func main() {}", as: "main.rayo", in: directory)

            // Without RAYOC, `rayo` compiles with the `rayoc` beside it.
            let environment = ProcessInfo.processInfo.environment.filter { $0.key.uppercased() != "RAYOC" }
            let exitCode = try rayoWithoutStandardInput(
                ["build", "main.rayo"],
                in: directory,
                environment: environment,
                running: rayo,
            )
            #expect(exitCode == 0)
        }
    }

    @Test(arguments: ["-o", "--check", "--"])
    func `a file named like one of rayoc's options is the file the command compiles`(name: borrowing String) throws {
        try withTemporaryDirectory { directory in
            _ = try save("func main() { print(1) }", as: copy name, in: directory)
            let result = rayo(["run", "--linker", "lld", "--", copy name], in: directory)
            #expect(result == CommandResult(exitCode: 0, output: "1\n", errors: ""))
        }
    }

    @Test func `check checks a file without 'main' as a library`() throws {
        try withTemporaryDirectory { directory in
            _ = try save("func double(_ n: Int) -> Int { n * 2 }", as: "lib.rayo", in: directory)
            #expect(rayo(["check", "lib.rayo"], in: directory) == CommandResult(exitCode: 0, output: "", errors: ""))
        }
    }

    @Test func `build makes no executable of a file without 'main', which is a library`() throws {
        try withTemporaryDirectory { directory in
            // Build a library.
            _ = try save("func double(_ n: Int) -> Int { n * 2 }", as: "lib.rayo", in: directory)
            #expect(rayo(["build", "lib.rayo"], in: directory) == libraryRejected)

            // Nothing is left beside the source.
            let executable = directory.appendingPathComponent(Executable.fileName("lib"))
            #expect(!FileManager.default.fileExists(atPath: executable.path))
        }
    }

    @Test func `run fails on a file without 'main', which is a library, and runs nothing`() throws {
        try withTemporaryDirectory { directory in
            _ = try save("func double(_ n: Int) -> Int { n * 2 }", as: "lib.rayo", in: directory)
            #expect(rayo(["run", "lib.rayo"], in: directory) == libraryRejected)
        }
    }

    @Test func `a file rayoc can't read fails the command with rayoc's error`() throws {
        try withTemporaryDirectory { directory in
            #expect(rayo(["run", "missing.rayo"], in: directory) ==
                CommandResult(exitCode: 1, output: "", errors: "rayoc: can't read 'missing.rayo'\n"))
        }
    }

    @Test(arguments: [
        ([:], "/tools/bin/" + Executable.fileName("rayoc")),
        (["RAYOC": ""], "/tools/bin/" + Executable.fileName("rayoc")),
        (["RAYOC": "/other/rayoc"], "/other/rayoc"),
    ])
    func `rayo compiles with the rayoc that RAYOC names, or else the one beside it`(
        environment: borrowing [String: String],
        expected: borrowing String,
    ) {
        let compiler = Driver.compiler(in: environment, beside: URL(fileURLWithPath: "/tools/bin/rayo"))
        #expect(compiler.path == copy expected)
    }
}
