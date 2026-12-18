import Testing
import RayoCompiler
import RayoDiagnostics

/// What a run of the compiler gave, and the files it wrote.
private struct Compiled {
    var result: CompilerResult
    var written: [String: [UInt8]]
}

/// Runs the compiler with `arguments` over the source files `files` holds, where `writable` says whether a file
/// may be written.
private func compile(
    _ arguments: borrowing [String], files: borrowing [String: String] = [:], writable: consuming Bool = true,
) -> Compiled {
    var written: [String: [UInt8]] = [:]
    let result = Compiler.run(arguments, readFile: { files[$0].map { Array($0.utf8) } }) { path, bytes in
        // A file that can't be written keeps nothing.
        guard writable else { return false }
        written[path] = bytes
        return true
    }
    return Compiled(result: consume result, written: consume written)
}

/// The name of the C library's function that std's prelude writes to a file through on the host.
#if os(Windows)
private let hostWrite = "_write"
#else
private let hostWrite = "write"
#endif

/// Whether `bytes` start as an object file for the host does: a 64-bit Mach-O file, an ELF one, or a COFF one for
/// the host's architecture.
private func isObjectFile(_ bytes: borrowing [UInt8]) -> Bool {
    let machO: [UInt8] = [0xCF, 0xFA, 0xED, 0xFE]
    let elf: [UInt8] = [0x7F, 0x45, 0x4C, 0x46]
    // A COFF object file has no magic number; it starts with the machine it is for, little-endian: 0xAA64 for
    // arm64, and 0x8664 for x86-64.
    #if arch(arm64)
    let coff: [UInt8] = [0x64, 0xAA]
    #elseif arch(x86_64)
    let coff: [UInt8] = [0x64, 0x86]
    #endif
    return bytes.starts(with: machO) || bytes.starts(with: elf) || bytes.starts(with: coff)
}

struct CompilerTests {
    @Test func `a typed invocation reports a failed object write`() {
        var files = InMemoryFileSystem(["game.rayo": Array("func main() {}".utf8)], writable: false)
        let invocation = CompilerInvocation(
            path: "game.rayo",
            output: .objectFile(path: "game.o", build: .debug),
        )

        let result = Compiler.run(invocation, files: &files)
        #expect(result.exitCode == 1)
        #expect(result.errors == "rayoc: can't write 'game.o'\n")
        #expect(files.written.isEmpty)
    }

    @Test func `a typed invocation reads the source and writes the requested object`() {
        var files = InMemoryFileSystem(["game.rayo": Array("func main() {}".utf8)])
        let invocation = CompilerInvocation(
            path: "game.rayo",
            output: .objectFile(path: "game.o", build: .debug),
        )

        let result = Compiler.run(invocation, files: &files)
        #expect(result.exitCode == 0)
        #expect(files.readPaths == ["game.rayo"])
        #expect(isObjectFile(files.written["game.o"] ?? []))
    }

    @Test(arguments: ["--emit=checked", "--emit=ir"])
    func `nested matches identify each case and its own payload in both dumps`(option: borrowing String) {
        let source = """
            enum Inner { case idle, hit(Int) }
            enum Outer { case empty, other(Bool), wrap(Inner) }
            func main() {
                let event = Outer.wrap(.hit(3))
                when &event {
                    .wrap(.hit(n)) where n > 0 { print(n) }
                    else {}
                }
            }
            """
        let result = compile([copy option, "a.rayo"], files: ["a.rayo": source]).result
        #expect(result.errors.isEmpty)
        #expect(result.standardOutput.contains("discriminant"))
        #expect(!result.standardOutput.contains("is_case"))
        if option == "--emit=checked" {
            #expect(result.standardOutput.contains("tag .wrap"))
            #expect(result.standardOutput.contains("tag .hit"))
        }
        #expect(result.standardOutput.contains(".wrap[0]"))
        #expect(result.standardOutput.contains(".hit[0]"))
    }

    @Test func `multi-case dispatch reads the discriminant once and switches on its value`() {
        let source = """
            enum State { case ready, running, done }
            func code(_ state: State) -> Int {
                when state { .running { 2 } .ready { 1 } .done { 3 } }
            }
            func main() { print(code(.running)) }
            """
        let result = compile(["--emit=ir", "a.rayo"], files: ["a.rayo": source]).result
        #expect(result.errors.isEmpty)
        let lines = result.standardOutput.split(separator: "\n")
        #expect(lines.filter { $0.contains("discriminant ") }.count == 1)
        #expect(lines.filter { $0.contains("switch_int ") }.count == 1)
    }

    @Test(arguments: [["--parse"], ["--check"], ["--emit=checked"], ["--emit=ir"], ["-o", "a.o"]])
    func `only parsing stops before ownership errors block output`(options: borrowing [String]) {
        let source = """
            func main() {
                let x = 1
                _ = consume x
                print(x)
            }
            """
        let compiled = compile(options + ["a.rayo"], files: ["a.rayo": source])
        let parseOnly = options == ["--parse"]
        let expected: [ErrorCode] = parseOnly ? [] : [.usedAfterMove(name: "x")]
        #expect(compiled.result.exitCode == (parseOnly ? 0 : 1))
        #expect(compiled.result.diagnostics.map(\.code) == expected)
        #expect(compiled.result.standardOutput.isEmpty)
        #expect(compiled.written.isEmpty)
    }

    @Test func `'--check' checks the file, and writes nothing`() {
        let compiled = compile(["--check", "a.rayo"], files: ["a.rayo": "func main() { print(1) }"])
        #expect(compiled.result == CompilerResult(exitCode: 0, errors: ""))
        #expect(compiled.written.isEmpty)
    }

    @Test(arguments: ["func double(_ n: Int) -> Int { n * 2 }", ""])
    func `'--check' checks a file without 'main' as a library`(source: borrowing String) {
        let library = compile(["--check", "lib.rayo"], files: ["lib.rayo": copy source])
        #expect(library.result == CompilerResult(exitCode: 0, errors: ""))
    }

    @Test func `'--check' reports only a library's own errors, and no missing 'main'`() {
        let wrong = compile(["--check", "lib.rayo"], files: ["lib.rayo": "func f() { print(x) }"])
        #expect(wrong.result.diagnostics.map(\.code) == [.notDeclared(name: "x")])
    }

    @Test func `'--parse' parses the file and checks nothing, so a file whose only errors are type errors passes`() {
        let compiled = compile(["--parse", "a.rayo"], files: ["a.rayo": "func main() {\n    print(nope)\n}"])
        #expect(compiled.result == CompilerResult(exitCode: 0, errors: ""))
        #expect(compiled.written.isEmpty)
    }

    @Test func `the usage names '--parse'`() {
        let usage = compile([]).result.errors
        #expect(usage.contains("rayoc --parse [--] <file>\n"))
        #expect(usage.contains("  --parse         parse the file"))
    }

    @Test func `'--emit=ir' prints the Rayo IR of a file that checks, and writes nothing`() {
        let compiled = compile(["--emit=ir", "a.rayo"], files: ["a.rayo": "func main() {\n    print(1)\n}"])
        #expect(compiled.result.exitCode == 0 && compiled.result.errors.isEmpty)
        #expect(compiled.result.standardOutput.hasPrefix("""
            main "main.main()"

            func "main.main()"() -> Void {
            bb0:
              _ = call "std.print(_: Int)"(1) @2:5-2:13
              return
            }

            """))
        #expect(compiled.written.isEmpty)
    }

    @Test func `'--emit=ir' prints the IR the emitter receives, with each access and local ended after its last use`() {
        let source = "func main() {\n    let x = 1\n    show(&x)\n}\nfunc show(_ n: &Int) {}"
        let compiled = compile(["--emit=ir", "a.rayo"], files: ["a.rayo": source])
        #expect(compiled.result.standardOutput.hasPrefix("""
            main "main.main()"

            func "main.main()"() -> Void {
              let %0 x: Int @2:9-2:10
            bb0:
              declare %0
              %0 @2:9-2:10 = operand 1 @2:13-2:14
              begin a0 read %0 @3:10-3:12
              _ = call "main.show(_: &Int)"(a0) @3:5-3:13
              end a0
              retire %0
              return
            }

            func "main.show(_: &Int)"(_: &Int) -> Void {
              param %0 n: &Int @5:13-5:14
            bb0:
              return
            }

            """))
    }

    @Test func `'--emit=ir' prints std's functions after the program's, each named by its module`() throws {
        // std's `print` calls std's `printDecimal`, which the program's own takes no call of.
        let source = """
            func main() {
                print(1)
                printDecimal(2, negative: false)
            }
            func printDecimal(_ magnitude: UInt, negative: Bool) {
                print(magnitude)
                print(negative)
            }
            """
        let text = compile(["--emit=ir", "a.rayo"], files: ["a.rayo": source]).result.standardOutput
        // The program's `printDecimal` and std's are two functions of one name, each named by its module.
        let signature = "printDecimal(_: UInt, negative: Bool)\"(_: UInt, negative: Bool) -> Void {"
        let program = try #require(text.firstRange(of: "func \"main.\(signature)"))
        let std = try #require(text.firstRange(of: "func \"std.\(signature)"))
        #expect(program.upperBound < std.lowerBound)
    }

    @Test func `'--emit=ir' prints the std functions the program calls, and none it doesn't`() throws {
        let source = "func main() {\n    print(1)\n}"
        let text = compile(["--emit=ir", "a.rayo"], files: ["a.rayo": source]).result.standardOutput
        #expect(text.contains(#"func "std.print(_: Int)"(_: Int) -> Void {"#))
        #expect(!text.contains(#"std.print(_: Bool)"#))
    }

    @Test(arguments: ["--emit=checked", "--emit=ir"])
    func `dumps show enum cases with their tags and payloads alongside ordinary structs`(option: borrowing String) {
        let source = """
            enum Terrain { case road, mud }
            enum Event {
                case stride(Terrain, sprint: Bool)
                case snare(armed: Bool)
                case dusk
            }
            struct Target(let bounty: Int)
            func main() {}
            """
        let result = compile([copy option, "a.rayo"], files: ["a.rayo": source]).result
        #expect(result.exitCode == 0)
        #expect(result.standardOutput.hasPrefix("""
            enum Terrain [tag UInt8] {
              case 0 road
              case 1 mud
            }

            enum Event [tag UInt8] {
              case 0 stride(Terrain, sprint: Bool)
              case 1 snare(armed: Bool)
              case 2 dusk
            }

            struct Target {
              let bounty: Int
            }

            """))
    }

    @Test func `'--emit=checked' prints the checked program of a file that checks, and writes nothing`() {
        let compiled = compile(["--emit=checked", "a.rayo"], files: ["a.rayo": "func main() {\n    print(1)\n}"])
        #expect(compiled.result.exitCode == 0 && compiled.result.errors.isEmpty)
        #expect(compiled.result.standardOutput.hasPrefix("""
            main "main.main()"

            func "main.main()"() -> Void {
              expression
                call "std.print(_: Int)": Void @2:5-2:13
                  integer 1: Int @2:11-2:12
            }

            """))
        #expect(compiled.written.isEmpty)
    }

    @Test(arguments: ["--emit=checked", "--emit=ir"])
    func `'--emit' prints nothing for a file that doesn't check, and reports its errors`(option: borrowing String) {
        let source = "func main() {\n    let x = 1\n    let y = consume x\n    print(x)\n}"
        let compiled = compile([copy option, "a.rayo"], files: ["a.rayo": source])
        #expect(compiled.result.exitCode == 1)
        #expect(compiled.result.diagnostics.map(\.code) == [.usedAfterMove(name: "x")])
        #expect(compiled.result.standardOutput.isEmpty)
    }

    @Test func `the usage names each dump '--emit' prints`() {
        let usage = compile([]).result.errors
        #expect(usage.contains("rayoc --emit=checked|ir [--] <file>\n"))
        #expect(usage.contains("--emit=checked"))
        #expect(usage.contains("--emit=ir"))
    }

    @Test(arguments: [[], ["--debug"], ["--release"]])
    func `'-o' makes no object code of a file without 'main', which is a library`(mode: borrowing [String]) {
        let compiled = compile(mode + ["-o", "lib.o", "lib.rayo"],
                               files: ["lib.rayo": "func double(_ n: Int) -> Int { n * 2 }"])
        #expect(compiled.result.exitCode == 1)
        #expect(compiled.result.diagnostics.map(\.code) == [.noMain])
        #expect(compiled.result.errors == """
            lib.rayo:1:1: error[E0201]: the file has no 'main' function, so it can't be built into \
            an executable or run

            """)
        #expect(compiled.written.isEmpty)
    }

    @Test(arguments: [[], ["--debug"], ["--release"]])
    func `'-o' writes the file's object code to the path it names, in either build mode`(
        mode: borrowing [String],
    ) throws {
        let compiled = compile(mode + ["-o", "a.o", "a.rayo"], files: ["a.rayo": "func main() { print(1) }"])
        #expect(compiled.result == CompilerResult(exitCode: 0, errors: ""))
        #expect(Array(compiled.written.keys) == ["a.o"])
        #expect(isObjectFile(try #require(compiled.written["a.o"])))
    }

    @Test func `a program that prints compiles from its own file alone, since std's prelude is inside rayoc`() {
        var read: [String] = []
        let result = Compiler.run(["-o", "a.o", "a.rayo"], readFile: { path in
            read.append(path)
            return path == "a.rayo" ? Array("func main() {\n    print(1)\n}".utf8) : nil
        }) { _, _ in true }
        #expect(result == CompilerResult(exitCode: 0, errors: ""))
        #expect(read == ["a.rayo"])
    }

    @Test func `a program sees every declaration of std's prelude, so 'write' is declared on POSIX alone`() {
        let source = "func main() {\n    let b: UInt8 = 33\n    _ = unsafe write(1, ptr(to: b), 1)\n}"
        let compiled = compile(["-o", "a.o", "a.rayo"], files: ["a.rayo": source])
        #if os(Windows)
        #expect(compiled.result.diagnostics.map(\.code) == [.notDeclared(name: "write")])
        #else
        #expect(compiled.result == CompilerResult(exitCode: 0, errors: ""))
        #endif
    }

    // Each C function a check rejects for its symbol fails, so the IR declares each symbol once, as its rules ask.
    @Test(arguments: [
        """
        extern(c) func \(hostWrite)(_ fd: CInt, _ bytes: *UInt8, _ count: UInt16) -> Int
        func main() {
            print(1)
            let b: UInt8 = 33
            _ = unsafe \(hostWrite)(1, ptr(to: b), 1)
        }
        """,
        """
        extern(c) func abs(_ x: CInt) -> CInt
        extern(c) func abs(_ x: CLongLong) -> CLongLong
        func main() {
            print(Int(unsafe abs(-1)))
        }
        """,
    ], [["--check", "a.rayo"], ["--emit=checked", "a.rayo"], ["--emit=ir", "a.rayo"], ["-o", "a.o", "a.rayo"]])
    func `a C function of a C symbol another declares with other types fails the run with its one error`(
        source: borrowing String, arguments: borrowing [String],
    ) {
        let compiled = compile(arguments, files: ["a.rayo": copy source])
        #expect(compiled.result.exitCode == 1)
        #expect(compiled.result.diagnostics.count == 1)
        #expect(compiled.result.errors.split(separator: "\n").count == 1)
    }

    @Test func `a program's type error names its own path and position, though std's prelude is checked beside it`() {
        let compiled = compile(["--check", "a.rayo"], files: ["a.rayo": "func main() {\n    print(nope)\n}"])
        #expect(compiled.result.exitCode == 1)
        #expect(compiled.result.errors == "a.rayo:2:11: error[E0206]: 'nope' isn't declared\n")
    }

    @Test(arguments: [["--parse", "a.rayo"], ["--check", "a.rayo"], ["-o", "a.o", "a.rayo"]])
    func `a program's errors fail the run, each as the file's path, the position, the code and the message`(
        arguments: borrowing [String],
    ) {
        let compiled = compile(arguments, files: ["a.rayo": "func main() {\n    let = 1\n    x = )\n}"])
        #expect(compiled.result.exitCode == 1)
        #expect(compiled.result.diagnostics.map(\.code) == [
            .missingBindingName(found: .token("=")), .missingExpression(found: .token(")")),
        ])
        #expect(compiled.result.errors == """
            a.rayo:2:9: error[E0113]: expected the local's name, found '='
            a.rayo:3:9: error[E0115]: expected an expression, found ')'

            """)
        #expect(compiled.written.isEmpty)
    }

    @Test func `each place an error labels is shown after it, as the file's path, the position and the label`() {
        let source = "func main() {\n    let x = 1\n    let y = consume x\n    print(x)\n}"
        let compiled = compile(["--check", "a.rayo"], files: ["a.rayo": source])
        #expect(compiled.result.exitCode == 1)
        #expect(compiled.result.errors == """
            a.rayo:4:11: error[E0302]: 'x' was moved
            a.rayo:3:13: note: moved here

            """)
    }

    @Test(arguments: [
        (["--check", "--", "-o"], [String]()), (["--check", "--", "--"], []), (["-o", "a.o", "--", "--check"], ["a.o"]),
        (["--parse", "--", "--parse"], []),
    ])
    func `'--' ends the options, so the file after it may be named like one`(
        arguments: borrowing [String], written: borrowing [String],
    ) {
        let source = "func main() {}"
        let compiled = compile(arguments, files: ["-o": source, "--": source, "--check": source, "--parse": source])
        #expect(compiled.result == CompilerResult(exitCode: 0, errors: ""))
        #expect(Array(compiled.written.keys) == copy written)
    }

    @Test(arguments: [["--parse", "a.rayo"], ["--check", "a.rayo"]])
    func `a file that isn't UTF-8 is an error`(arguments: borrowing [String]) {
        let source = String(decoding: Array("func main() {\n    print(1) // é".utf8) + [0xFF], as: UTF8.self)
        let result = Compiler.run(arguments, readFile: { _ in Array(source.utf8.dropLast(3)) + [0xFF] }) {
            _, _ in true
        }
        #expect(result.exitCode == 1)
        #expect(result.diagnostics.map(\.code) == [.notUTF8])
    }

    @Test func `a file that can't be read fails the run`() {
        #expect(compile(["--check", "missing.rayo"]).result ==
            CompilerResult(exitCode: 1, errors: "rayoc: can't read 'missing.rayo'\n"))
    }

    @Test func `an object file that can't be written fails the run`() {
        let compiled = compile(["-o", "a.o", "a.rayo"], files: ["a.rayo": "func main() {}"], writable: false)
        #expect(compiled.result == CompilerResult(exitCode: 1, errors: "rayoc: can't write 'a.o'\n"))
    }

    @Test(arguments: [
        [], ["a.rayo"], ["--check"], ["-o"], ["-o", "a.o"], ["check", "a.rayo"], ["run", "a.rayo"],
        ["--check", "a.rayo", "b.rayo"], ["-o", "a.o", "a.rayo", "b.rayo"],
        ["--check", "-o", "a.o", "a.rayo"], ["-o", "a.o", "--check", "a.rayo"], ["--check", "--check", "a.rayo"],
        ["-o", "a.o", "-o", "b.o", "a.rayo"], ["--check", "--debug", "a.rayo"], ["--release", "--check", "a.rayo"],
        ["--debug", "--release", "-o", "a.o", "a.rayo"], ["--fast", "-o", "a.o", "a.rayo"],
        ["-o", "--check", "a.rayo"], ["-o", "a.o", "--debug"], ["--check", "--debug"],
        ["--check", "--"], ["--", "a.rayo"], ["--", "--check", "a.rayo"], ["--check", "--", "a.rayo", "b.rayo"],
        ["-o", "--", "a.rayo"], ["--check", "--", "--", "a.rayo"],
        ["--emit=asm", "a.rayo"], ["--emit", "a.rayo"], ["--emit=", "a.rayo"], ["--emit=ir", "--check", "a.rayo"],
        ["--check", "--emit=checked", "a.rayo"], ["--emit=ir", "-o", "a.o", "a.rayo"],
        ["--emit=ir", "--emit=checked", "a.rayo"], ["--emit=ir", "--debug", "a.rayo"], ["--emit=ir"],
        ["--warnings-as-errors", "--check", "a.rayo"], ["--check", "--warnings-as-errors", "a.rayo"],
        ["--warnings-as-errors", "-o", "a.o", "a.rayo"], ["--warnings-as-errors", "--emit=ir", "a.rayo"],
        ["--parse"], ["--check", "--parse"], ["--parse", "--parse", "a.rayo"], ["--parse", "--check", "a.rayo"],
        ["--check", "--parse", "a.rayo"], ["--parse", "--emit=ir", "a.rayo"], ["--parse", "-o", "a.o", "a.rayo"],
        ["--parse", "--debug", "a.rayo"],
    ])
    func `arguments that name no one compile print the usage, and write nothing`(arguments: borrowing [String]) {
        let compiled = compile(arguments, files: ["a.rayo": "func main() {}", "b.rayo": "func main() {}"])
        #expect(compiled.result.exitCode == 2)
        #expect(compiled.result.errors.hasPrefix("usage: rayoc --parse [--] <file>\n"))
        #expect(compiled.written.isEmpty)
    }
}
