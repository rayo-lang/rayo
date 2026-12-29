import Testing
import LLVM
import RayoLLVM
import RayoCheckedModule
import RayoDiagnostics
@testable import RayoCompiler
import RayoOwnership
import RayoSema
import RayoSource

/// An error at `line` of the file.
private func error(on line: Int) -> Diagnostic {
    let start = SourceCoordinate(line: line, column: 1, offset: line * 10)
    return Diagnostic(.noMain, at: RayoSource.SourceLocation(start, start))
}

/// The code of a warning, for a parameter `x` that no code reads.
private let warningCode = ErrorCode.unreadParameter(drop: DropStatement(.bare, dropping: "x"))

/// A warning at `line` of the file.
private func warning(on line: Int) -> Diagnostic {
    let start = SourceCoordinate(line: line, column: 1, offset: line * 10)
    return Diagnostic(warningCode, at: RayoSource.SourceLocation(start, start))
}

private let emptyMain = Array("func main() {}".utf8)

/// What `rayoc --check` gives for `a.rayo`, a file whose `main` calls `f`, checked for `target` beside `prelude` in
/// place of std's.
private func compiledCallingF(beside prelude: String, for target: Target) -> CompilerResult {
    var files = InMemoryFileSystem()
    let source = Array("func main() {\n    f()\n}".utf8)
    return Compiler.parse([source])
        .check(for: target, prelude: Array(prelude.utf8))
        .then(Compiler.lowerAndCheckOwnership)
        .finish(paths: Compiler.sourcePaths(compiling: ["a.rayo"]), files: &files)
}

struct PipelineTests {
    @Test func `a startup failure reports that compilation could not begin`() {
        let paths = Compiler.sourcePaths(compiling: ["a.rayo"])
        let result = CompilerResult.failure(.cannotStartCompilation, in: paths)

        #expect(result.exitCode == 1)
        #expect(result.errors == "rayoc: can't start compilation\n")
    }

    private enum FailingEmitter: ObjectCodeEmitter {
        static func objectCode(
            for program: borrowing OwnershipCheckedModule,
            sourcePaths: borrowing SourcePaths,
            build: borrowing Build,
        ) throws(LLVMError) -> [UInt8] {
            throw LLVMError(message: "target unavailable")
        }
    }

    @Test func `an emission failure follows earlier warnings without blaming a source file`() {
        // Force the backend to fail after a successful check.
        var files = InMemoryFileSystem()
        let paths = Compiler.sourcePaths(compiling: ["a.rayo"])
        let output = Compiler.parse([emptyMain])
            .complete(after: { _, found in found.append(warning(on: 2)) })
            .objectFile(at: "a.o", build: .debug, as: .executable, paths: paths, using: FailingEmitter.self)

        // The failure belongs to the stage result before any file access.
        #expect(output.diagnostics.map(\.code) == [warningCode, .emissionFailed(reason: "target unavailable")])
        let result = output.finish(paths: paths, files: &files)
        #expect(result.exitCode == 1)
        #expect(result.diagnostics.last?.range == nil)
        #expect(result.errors.hasPrefix("a.rayo:2:1: warning[E0318]"))
        #expect(result.errors.hasSuffix("\nrayoc: error[E0901]: object code generation failed: target unavailable\n"))
        #expect(files.written.isEmpty)
    }

    @Test func `source errors stop emission even when the module has an entry point`() {
        let paths = Compiler.sourcePaths(compiling: ["a.rayo"])
        let output = Compiler.parse([emptyMain])
            .complete(after: { _, found in found.append(error(on: 1)) })
            .objectFile(at: "a.o", build: .debug, as: .executable, paths: paths, using: FailingEmitter.self)
        #expect(output.diagnostics == [error(on: 1)])
    }

    @Test func `semantic checking yields a checked program before ownership checking rejects a use after move`() {
        let source = """
            func main() {
                let x = 1
                _ = consume x
                print(x)
            }
            """
        let parsed = Compiler.parse([Array(source.utf8)])
        let checked: Compilation<CheckedModule> = parsed.check()
        #expect(checked.diagnostics.isEmpty)
        let lowered = checked.then(Compiler.lowerAndCheckOwnership)
        #expect(lowered.diagnostics.map(\.code) == [.usedAfterMove(name: "x")])
    }

    @Test func `the checked dump keeps the checked program after ownership checking`() throws {
        var errors: [Diagnostic] = []
        let parsed: Compilation<ParsedModule> = Compiler.parse([emptyMain])
        let program = try parsed.checkedDump().value(reporting: &errors)
        #expect(program.bodies.count == 1)
        #expect(errors.isEmpty)
    }

    @Test func `a successful stage returns its result`() throws {
        var errors: [Diagnostic] = []
        let value = try Compilation(value: ">", diagnostics: []).value(reporting: &errors)
        #expect(value == ">")
        #expect(errors.isEmpty)
    }

    @Test func `each stage contributes errors and the final report sorts them by source location`() {
        var errors: [Diagnostic] = []
        let gathered = [error(on: 1), error(on: 2), error(on: 3)]
        #expect(throws: CompilationError.rejected(gathered)) {
            try Compilation(value: ">", diagnostics: [error(on: 3)])
                .then { value, found in
                    found.append(error(on: 1))
                    return value
                }
                .complete(after: { _, found in found.append(error(on: 2)) })
                .value(reporting: &errors)
        }
        #expect(errors == gathered)
    }

    @Test func `warnings leave the result available`() throws {
        var errors: [Diagnostic] = []
        let value = try Compilation(value: ">", diagnostics: [warning(on: 1)]).value(reporting: &errors)
        #expect(value == ">")
        #expect(errors == [warning(on: 1)])
    }

    @Test func `a missing result skips the next stage and preserves earlier errors`() {
        var errors: [Diagnostic] = []
        #expect(throws: CompilationError.rejected([error(on: 1)])) {
            try Compilation<String>(value: nil, diagnostics: [error(on: 1)])
                .then { value, _ in
                    Issue.record("no input for the next stage")
                    return value
                }
                .value(reporting: &errors)
        }
    }

    @Test func `a warning is shown as one, and doesn't fail the compile`() {
        var files = InMemoryFileSystem()
        let result = Compiler.parse([emptyMain])
            .validate()
            .complete(after: { _, found in found.append(warning(on: 1)) })
            .finish(paths: Compiler.sourcePaths(compiling: ["a.rayo"]), files: &files)
        #expect(result.exitCode == 0)
        #expect(result.diagnostics == [warning(on: 1)])
        #expect(result.errors == """
            a.rayo:1:1: warning[E0318]: the parameter 'x' is never read; write '_ = x' to drop it

            """)
    }

    @Test func `the warnings found before rayoc can't go on are shown before why`() {
        var files = InMemoryFileSystem(writable: false)
        let result = Compiler.parse([emptyMain])
            .objectFile(at: "a.o", build: .release, as: .executable, paths: Compiler.sourcePaths(compiling: ["a.rayo"]))
            .complete(after: { _, found in found.append(warning(on: 2)) })
            .finish(paths: Compiler.sourcePaths(compiling: ["a.rayo"]), files: &files)
        #expect(files.readPaths.isEmpty)
        #expect(result.exitCode == 1)
        #expect(result.errors.hasPrefix("a.rayo:2:1: warning[E0318]: "))
        #expect(result.errors.hasSuffix("\nrayoc: can't write 'a.o'\n"))
    }

    // A function of the prelude that the module doesn't call is dropped before the stages after checking, so the
    // program calls `f`.
    @Test(arguments: [
        // The prelude's `f` fails to declare, so the program's call of it reports nothing more.
        (
            "func f() {",
            "std/prelude.rayo:1:11: error[E0111]: expected '}' to close the block, found the end of the file\n",
        ),
        ("func f() {\n    let flag: Bool = 1\n}", "std/prelude.rayo:2:22: error[E0213]: expected Bool, found Int\n"),
        ("func f() {\n    var x = 1\n    x = 2\n}", """
            std/prelude.rayo:2:9: error[E0308]: the value assigned to 'x' is never read
            std/prelude.rayo:3:5: error[E0308]: the value assigned to 'x' is never read

            """),
    ])
    func `a fault in std's prelude is reported as the program's are, at its place in std's source`(
        prelude: String, shown: String,
    ) {
        let result = compiledCallingF(beside: prelude, for: .host)
        #expect(result.exitCode == 1)
        #expect(result.errors == shown)
    }

    @Test(arguments: [
        ("let flag: Bool = 1", "std/prelude.rayo:3:26: error[E0213]: expected Bool, found Int\n"),
        ("var x = 1\n        x = 2", """
            std/prelude.rayo:3:13: error[E0308]: the value assigned to 'x' is never read
            std/prelude.rayo:4:9: error[E0308]: the value assigned to 'x' is never read

            """),
    ])
    func `a fault in a branch of the prelude that only another target takes fails that target's compile alone`(
        fault: String, shown: String,
    ) throws {
        let host = Target.host
        let otherPlatform = try #require(Target.Platform.allCases.first { $0 != host.platform })
        let prelude = """
            static if target.platform == .\(otherPlatform.rawValue) {
                func f() {
                    \(fault)
                }
            } else {
                func f() {}
            }
            """
        #expect(compiledCallingF(beside: prelude, for: host).errors == "")

        let other = Target(platform: otherPlatform, architecture: host.architecture)
        #expect(compiledCallingF(beside: prelude, for: other).errors == shown)
    }

    @Test func `a function main doesn't reach reports its semantic errors and its ownership errors`() {
        let source = """
            func main() {}
            func f(x: &Int) {
                let y = consume x
                print(y)
            }
            func g() {
                let flag: Bool = 1
            }
            """
        #expect(errors(source) == [
            .moveFromParameter(name: "x", remedy: .copy),
            .typeMismatch(expected: "Bool", found: "Int"),
        ])
    }

    @Test func `an ownership error in a function of the prelude that the module doesn't call isn't reported`() {
        let prelude = "func f() {}\nfunc g() {\n    var x = 1\n    x = 2\n}"
        #expect(compiledCallingF(beside: prelude, for: .host).errors == "")
    }

    /// Gives the qualified name of each function it is handed to emit, one on each line, in place of object code.
    private enum NamingEmitter: ObjectCodeEmitter {
        static func objectCode(
            for program: borrowing OwnershipCheckedModule,
            sourcePaths: borrowing SourcePaths,
            build: borrowing Build,
        ) throws(LLVMError) -> [UInt8] {
            let functions = program.ir.functions
            return Array(functions.ids.map { functions[$0].qualifiedName }.joined(separator: "\n").utf8)
        }
    }

    // `unused` alone calls `print`, so ownership checking sees `print` and the emitter doesn't.
    @Test(arguments: [
        (ProductKind.executable, ["main.main()", "main.used()"]),
        (.library, ["std.print(_: Int)", "main.main()", "main.used()", "main.unused()"]),
    ])
    func `the emitter is handed the functions that the product reaches`(
        kind: ProductKind,
        emitted: [String],
    ) throws {
        // Compile a module in which `main` leaves one function uncalled.
        let source = "func main() { used() }\nfunc used() {}\nfunc unused() { print(1) }"
        let paths = Compiler.sourcePaths(compiling: ["a.rayo"])
        var errors: [Diagnostic] = []
        let object = try Compiler.parse([Array(source.utf8)])
            .check(as: kind, prelude: Array("func print(_ n: Int) { _ = n }".utf8))
            .then(Compiler.lowerAndCheckOwnership)
            .objectCode(build: .debug, paths: paths, using: NamingEmitter.self)
            .value(reporting: &errors)

        #expect(errors.isEmpty)
        #expect(String(decoding: object, as: UTF8.self).split(separator: "\n").map(String.init) == emitted)
    }

    @Test func `a file that can't be read stops the compile with why`() {
        var files = InMemoryFileSystem()
        let invocation = CompilerInvocation(path: "a.rayo", output: .objectFile(path: "a.o", build: .release))
        let result = Compiler.run(invocation, files: &files)
        #expect(files.written.isEmpty)
        #expect(result.exitCode == 1)
        #expect(result.errors == "rayoc: can't read 'a.rayo'\n")
    }
}
