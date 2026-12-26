import Testing
import RayoCompiler
import RayoDiagnostics
import RayoLLVM

/// What a run of the compiler gave, and the files it wrote.
private struct Compiled {
    var result: CompilerResult
    var written: [String: [UInt8]]
}

/// Compiles one source file in memory and records any object code the compiler writes.
private func compile(
    _ output: consuming CompilerInvocation.Output, _ source: String? = nil,
    path: String = "a.rayo", writable: consuming Bool = true,
) -> Compiled {
    var files = InMemoryFileSystem(source.map { [path: Array($0.utf8)] } ?? [:], writable: writable)
    let invocation = CompilerInvocation(path: path, output: consume output)
    let result = Compiler.run(invocation, files: &files)
    return Compiled(result: consume result, written: files.written)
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
    @Test func `a missing second input names its own path`() {
        var files = InMemoryFileSystem(["start.rayo": Array("func main() {}".utf8)])
        let invocation = CompilerInvocation(path: "start.rayo", additionalFiles: ["missing.rayo"], output: .check)

        let result = Compiler.run(invocation, files: &files)
        #expect(result.errors == "rayoc: can't read 'missing.rayo'\n")
    }

    @Test func `a named library keeps declarations on both sides of main`() {
        var files = InMemoryFileSystem([
            "a.rayo": Array("func first() {}\nfunc main(_ x: Int) -> Int { x }".utf8),
            "b.rayo": Array("func last() {}".utf8),
        ])
        let invocation = CompilerInvocation(
            path: "a.rayo",
            additionalFiles: ["b.rayo"],
            moduleName: .init("games"),
            product: .library,
            output: .dump(.ir),
        )

        let result = Compiler.run(invocation, files: &files)
        #expect(result.errors.isEmpty)
        #expect(result.standardOutput.contains("games.first("))
        #expect(result.standardOutput.contains("games.main("))
        #expect(result.standardOutput.contains("games.last("))
    }

    @Test(arguments: Build.allCases)
    func `a library accepts an ordinary main in object output`(build: Build) throws {
        // A library may give main an ordinary parameter and result.
        var files = InMemoryFileSystem([
            "games.rayo": Array("func main(_ n: Int) -> Int { n }\nfunc score() -> Int { 42 }".utf8),
        ])
        let invocation = CompilerInvocation(
            path: "games.rayo",
            moduleName: .init("games"),
            product: .library,
            output: .objectFile(path: "games.o", build: build),
        )

        // Emission must succeed without an entry point.
        let result = Compiler.run(invocation, files: &files)
        #expect(result.errors.isEmpty)
        let bytes = try #require(files.written["games.o"])
        #expect(isObjectFile(bytes))
    }

    @Test func `a module resolves a call before the file declaring its type and function`() {
        // Put the entry point first to exercise forward lookup across files.
        var files = InMemoryFileSystem([
            "start.rayo": Array("func main() { print(score(Player(hp: 5))) }".utf8),
            "player.rayo": Array("struct Player(let hp: Int)\nfunc score(_ p: Player) -> Int { p.hp }".utf8),
        ])
        let invocation = CompilerInvocation(path: "start.rayo", additionalFiles: ["player.rayo"], output: .dump(.ir))

        // The call and its target must survive lowering in the same module.
        let result = Compiler.run(invocation, files: &files)
        #expect(result.errors.isEmpty)
        #expect(result.standardOutput.contains("main.score("))
        #expect(files.readPaths == ["start.rayo", "player.rayo"])
    }

    @Test(arguments: CompilerInvocation.Dump.allCases)
    func `a dump says which file each position is in, after the first file's`(dump: CompilerInvocation.Dump) {
        // Give each file a value at a position of its own.
        var files = InMemoryFileSystem([
            "start.rayo": Array("func main() { print(score(7)) }".utf8),
            "player.rayo": Array("func score(_ n: Int) -> Int {\n    n\n}".utf8),
        ])
        let invocation = CompilerInvocation(path: "start.rayo", additionalFiles: ["player.rayo"], output: .dump(dump))
        let result = Compiler.run(invocation, files: &files)
        #expect(result.errors.isEmpty)

        // The call lies in the first file, and the parameter's use in the second.
        #expect(result.standardOutput.contains("@1:21-1:29"))
        #expect(result.standardOutput.contains("@#1 2:5-2:6"))
        #expect(!result.standardOutput.contains("@2:5-2:6"))
    }

    @Test func `diagnostics use the file and position of the failing declaration`() {
        var files = InMemoryFileSystem([
            "start.rayo": Array("func main() { helper() }".utf8),
            "helper.rayo": Array("func helper() {\n    print(missing)\n}".utf8),
        ])
        let invocation = CompilerInvocation(path: "start.rayo", additionalFiles: ["helper.rayo"], output: .check)

        // An error in a sibling file belongs to that file even when called from the entry point.
        let result = Compiler.run(invocation, files: &files)
        #expect(result.exitCode == 1)
        #expect(result.errors.hasPrefix("helper.rayo:2:11: error[E0206]"))
    }

    @Test(arguments: CompilerInvocation.Dump.allCases)
    func `nested matches identify each case and its own payload in both dumps`(
        dump: borrowing CompilerInvocation.Dump,
    ) {
        // Dump a match that tests a case within another's payload.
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
        let result = compile(.dump(copy dump), source).result
        #expect(result.errors.isEmpty)

        // Expect a test of each case, which the checked program writes as a pattern, and a read of what each holds.
        #expect(!result.standardOutput.contains("is_case"))
        if copy dump == .checked {
            #expect(result.standardOutput.contains("pattern .wrap(.hit(_))"))
        } else {
            #expect(result.standardOutput.contains("discriminant"))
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
        let result = compile(.dump(.ir), source).result
        #expect(result.errors.isEmpty)
        let lines = result.standardOutput.split(separator: "\n")
        #expect(lines.filter { $0.contains("discriminant ") }.count == 1)
        #expect(lines.filter { $0.contains("switch_int ") }.count == 1)
    }

    @Test(arguments: [
        CompilerInvocation.Output.parse, .check, .dump(.checked), .dump(.ir), .objectFile(path: "a.o", build: .release),
    ])
    func `only parsing stops before ownership errors block output`(output: CompilerInvocation.Output) {
        let source = """
            func main() {
                let x = 1
                _ = consume x
                print(x)
            }
            """
        let compiled = compile(output, source)
        let parseOnly = if case .parse = output { true } else { false }
        let expected: [ErrorCode] = parseOnly ? [] : [.usedAfterMove(name: "x")]
        #expect(compiled.result.exitCode == (parseOnly ? 0 : 1))
        #expect(compiled.result.diagnostics.map(\.code) == expected)
        #expect(compiled.result.standardOutput.isEmpty)
        #expect(compiled.written.isEmpty)
    }

    @Test(arguments: [
        CompilerInvocation.Output.check, .dump(.checked), .dump(.ir), .objectFile(path: "a.o", build: .release),
    ])
    func `an ownership error blocks output even in a function main doesn't reach`(output: CompilerInvocation.Output) {
        let source = """
            struct P(var x: Int)
            func bad(_ p: P) { _ = consume p; _ = consume p }
            func main() { print(1) }
            """
        let compiled = compile(output, source)
        #expect(compiled.result.exitCode == 1)
        #expect(compiled.result.diagnostics.map(\.code) == [.usedAfterMove(name: "p")])
        #expect(compiled.result.standardOutput.isEmpty)
        #expect(compiled.written.isEmpty)
    }

    @Test(arguments: CompilerInvocation.Dump.allCases)
    func `dumps of an executable leave out the functions main doesn't reach`(dump: CompilerInvocation.Dump) {
        let source = "func main() { used() }\nfunc used() {}\nfunc unused() { print(1) }"
        let result = compile(.dump(dump), source).result
        #expect(result.exitCode == 0)
        #expect(result.standardOutput.contains("used()"))
        #expect(!result.standardOutput.contains("unused()"))
        #expect(!result.standardOutput.contains("print"))
    }

    @Test func `checking the file writes nothing`() {
        let compiled = compile(.check, "func main() { print(1) }")
        #expect(compiled.result == CompilerResult(exitCode: 0, errors: ""))
        #expect(compiled.written.isEmpty)
    }

    @Test(arguments: ["func double(_ n: Int) -> Int { n * 2 }", ""])
    func `checking accepts a file without 'main' as a library`(source: borrowing String) {
        let library = compile(.check, copy source, path: "lib.rayo")
        #expect(library.result == CompilerResult(exitCode: 0, errors: ""))
    }

    @Test func `checking reports only a library's own errors, and no missing 'main'`() {
        let wrong = compile(.check, "func f() { print(x) }", path: "lib.rayo")
        #expect(wrong.result.diagnostics.map(\.code) == [.notDeclared(name: "x")])
    }

    @Test func `parsing accepts a file with type errors`() {
        let compiled = compile(.parse, "func main() {\n    print(nope)\n}")
        #expect(compiled.result == CompilerResult(exitCode: 0, errors: ""))
        #expect(compiled.written.isEmpty)
    }

    @Test func `the IR dump prints the Rayo IR of a file that checks, and writes nothing`() {
        let compiled = compile(.dump(.ir), "func main() {\n    print(1)\n}")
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

    @Test func `the IR dump prints the IR the emitter receives, with each access and local ended after its last use`() {
        let source = "func main() {\n    let x = 1\n    show(&x)\n}\nfunc show(_ n: &Int) {}"
        let compiled = compile(.dump(.ir), source)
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

    @Test func `the IR dump prints std's functions after the program's, each named by its module`() throws {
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
        let text = compile(.dump(.ir), source).result.standardOutput
        // The program's `printDecimal` and std's are two functions of one name, each named by its module.
        let signature = "printDecimal(_: UInt, negative: Bool)\"(_: UInt, negative: Bool) -> Void {"
        let program = try #require(text.firstRange(of: "func \"main.\(signature)"))
        let std = try #require(text.firstRange(of: "func \"std.\(signature)"))
        #expect(program.upperBound < std.lowerBound)
    }

    @Test func `the IR dump prints the std functions the program calls, and none it doesn't`() throws {
        let source = "func main() {\n    print(1)\n}"
        let text = compile(.dump(.ir), source).result.standardOutput
        #expect(text.contains(#"func "std.print(_: Int)"(_: Int) -> Void {"#))
        #expect(!text.contains(#"std.print(_: Bool)"#))
    }

    @Test(arguments: CompilerInvocation.Dump.allCases)
    func `dumps show enum tags and payloads alongside structs`(dump: CompilerInvocation.Dump) {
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
        let result = compile(.dump(dump), source).result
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

    @Test func `the checked dump prints the checked program of a file that checks, and writes nothing`() {
        let compiled = compile(.dump(.checked), "func main() {\n    print(1)\n}")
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

    @Test(arguments: CompilerInvocation.Dump.allCases)
    func `a dump prints nothing for a file that doesn't check, and reports its errors`(dump: CompilerInvocation.Dump) {
        let source = "func main() {\n    let x = 1\n    let y = consume x\n    print(x)\n}"
        let compiled = compile(.dump(dump), source)
        #expect(compiled.result.exitCode == 1)
        #expect(compiled.result.diagnostics.map(\.code) == [.usedAfterMove(name: "x")])
        #expect(compiled.result.standardOutput.isEmpty)
    }

    @Test(arguments: [Build.debug, .release])
    func `the compiler makes no object code of a file without 'main', which is a library`(mode: Build) {
        let source = "func double(_ n: Int) -> Int { n * 2 }"
        let compiled = compile(.objectFile(path: "lib.o", build: mode), source, path: "lib.rayo")
        #expect(compiled.result.exitCode == 1)
        #expect(compiled.result.diagnostics.map(\.code) == [.noMain])
        #expect(compiled.result.errors == """
            lib.rayo:1:1: error[E0201]: the module has no 'main' function, so it can't be built into \
            an executable or run

            """)
        #expect(compiled.written.isEmpty)
    }

    @Test(arguments: [Build.debug, .release])
    func `the compiler writes the file's object code to the path it names, in either build mode`(
        mode: Build,
    ) throws {
        let compiled = compile(.objectFile(path: "a.o", build: mode), "func main() { print(1) }")
        #expect(compiled.result == CompilerResult(exitCode: 0, errors: ""))
        #expect(Array(compiled.written.keys) == ["a.o"])
        #expect(isObjectFile(try #require(compiled.written["a.o"])))
    }

    @Test func `a program that prints compiles from its own file alone, since std's prelude is inside rayoc`() {
        var files = InMemoryFileSystem(["a.rayo": Array("func main() {\n    print(1)\n}".utf8)])
        let invocation = CompilerInvocation(path: "a.rayo", output: .objectFile(path: "a.o", build: .release))
        let result = Compiler.run(invocation, files: &files)
        #expect(result == CompilerResult(exitCode: 0, errors: ""))
        #expect(files.readPaths == ["a.rayo"])
        #expect(files.written["a.o"] != nil)
    }

    @Test func `a program sees every declaration of std's prelude, so 'write' is declared on POSIX alone`() {
        let source = "func main() {\n    let b: UInt8 = 33\n    _ = unsafe write(1, ptr(to: b), 1)\n}"
        let compiled = compile(.objectFile(path: "a.o", build: .release), source)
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
    ], [CompilerInvocation.Output.check, .dump(.checked), .dump(.ir), .objectFile(path: "a.o", build: .release)])
    func `a C function of a C symbol another declares with other types fails the run with its one error`(
        source: borrowing String, output: CompilerInvocation.Output,
    ) {
        let compiled = compile(output, copy source)
        #expect(compiled.result.exitCode == 1)
        #expect(compiled.result.diagnostics.count == 1)
        #expect(compiled.result.errors.split(separator: "\n").count == 1)
    }

    @Test func `a program's type error names its own path and position, though std's prelude is checked beside it`() {
        let compiled = compile(.check, "func main() {\n    print(nope)\n}")
        #expect(compiled.result.exitCode == 1)
        #expect(compiled.result.errors == "a.rayo:2:11: error[E0206]: 'nope' isn't declared\n")
    }

    @Test(arguments: [CompilerInvocation.Output.parse, .check, .objectFile(path: "a.o", build: .release)])
    func `a program's errors fail the run, each as the file's path, the position, the code and the message`(
        output: CompilerInvocation.Output,
    ) {
        let compiled = compile(output, "func main() {\n    let = 1\n    x = )\n}")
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

    @Test func `each note of an error is shown after it, as the file's path, the position and what happened there`() {
        let source = "func main() {\n    let x = 1\n    let y = consume x\n    print(x)\n}"
        let compiled = compile(.check, source)
        #expect(compiled.result.exitCode == 1)
        #expect(compiled.result.errors == """
            a.rayo:4:11: error[E0302]: 'x' was moved
            a.rayo:3:13: note: moved here

            """)
    }

    @Test(arguments: [CompilerInvocation.Output.parse, .check])
    func `a file that isn't UTF-8 is an error`(output: CompilerInvocation.Output) {
        let source = String(decoding: Array("func main() {\n    print(1) // é".utf8) + [0xFF], as: UTF8.self)
        let invocation = CompilerInvocation(path: "a.rayo", output: output)
        var files = InMemoryFileSystem(["a.rayo": Array(source.utf8.dropLast(3)) + [0xFF]])
        let result = Compiler.run(invocation, files: &files)
        #expect(result.exitCode == 1)
        #expect(result.diagnostics.map(\.code) == [.notUTF8])
    }

    @Test func `a file that can't be read fails the run`() {
        #expect(compile(.check, path: "missing.rayo").result ==
            CompilerResult(exitCode: 1, errors: "rayoc: can't read 'missing.rayo'\n"))
    }

    @Test func `an object file that can't be written fails the run`() {
        let compiled = compile(.objectFile(path: "a.o", build: .release), "func main() {}", writable: false)
        #expect(compiled.result == CompilerResult(exitCode: 1, errors: "rayoc: can't write 'a.o'\n"))
    }

    @Test func `an object file that would replace a source is refused before the module is checked`() {
        // The module has an error of its own, which goes unreported.
        let compiled = compile(.objectFile(path: "a.rayo", build: .release), "func main() { print(missing) }")
        let message = "rayoc: can't write 'a.rayo' over the source file 'a.rayo'\n"
        #expect(compiled.result == CompilerResult(exitCode: 1, errors: message))
        #expect(compiled.written.isEmpty)
    }
}
