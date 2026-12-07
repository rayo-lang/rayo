import Testing
import RayoDriver
import RayoRuntime

struct PreludeTests {
    @Test(arguments: [["--debug"], ["--release"]])
    func `'print' writes an Int, a UInt or a Bool in full, and a newline`(mode: [String]) {
        let source = """
            func main() {
                print(-9223372036854775808)
                let u: UInt = 18446744073709551615
                print(u)
                print(0)
                print(true)
                print(false)
            }
            """
        #expect(run(source, options: mode) == CommandResult(
            exitCode: 0, output: "-9223372036854775808\n18446744073709551615\n0\ntrue\nfalse\n", errors: "",
        ))
    }

    @Test(arguments: [["--debug"], ["--release"]])
    func `'print' takes a number as an Int, and a copy of an Int place, which stays usable`(mode: [String]) {
        let source = """
            func main() {
                print(1)
                print(-1)
                print(1 + 2)
                print(f())
                var x = 5
                print(x)
                x += 1
                print(x)
            }
            func f() -> Int { -4 }
            """
        #expect(run(source, options: mode) == CommandResult(
            exitCode: 0, output: "1\n-1\n3\n-4\n5\n6\n", errors: "",
        ))
    }

    @Test(arguments: [["--debug"], ["--release"]])
    func `a program's own 'print' of an Int takes its calls, and the prelude's still prints a Bool`(mode: [String]) {
        // The program's `print` writes its Int plus 100, through the prelude's `print` of a UInt.
        let source = """
            func main() {
                print(7)
                print(true)
            }
            func print(_ x: Int) {
                print(UInt(x) + 100)
            }
            """
        #expect(run(source, options: mode) == CommandResult(exitCode: 0, output: "107\ntrue\n", errors: ""))
    }

    @Test(arguments: [["--debug"], ["--release"]])
    func `a program's own 'write' leaves 'print' as it is, since the prelude's code sees its own 'write'`(
        mode: [String],
    ) {
        let prints = "func main() {\n    print(-12)\n    print(true)\n}"
        let expected = CommandResult(exitCode: 0, output: "-12\ntrue\n", errors: "")
        #expect(run(prints, options: mode) == expected)
        #expect(run(prints + "\nfunc write(_ x: Int) {\n    print(x * 2)\n}", options: mode) == expected)
    }

    @Test(arguments: [["--debug"], ["--release"]])
    func `'writeStandardOutput' writes a line's bytes from the given start to its last`(mode: [String]) {
        let source = """
            func main() {
                var line: [22 of UInt8] = .init(repeating: 65)
                line[21] = 10
                writeStandardOutput(line, from: 0)
                writeStandardOutput(line, from: 19)
                writeStandardOutput(line, from: 21)
            }
            """
        let expected = "AAAAAAAAAAAAAAAAAAAAA\nAA\n\n"
        #expect(run(source, options: mode) == CommandResult(exitCode: 0, output: expected, errors: ""))
    }

    @Test(arguments: [["--debug"], ["--release"]])
    func `'writeStandardOutput' panics and writes nothing when its start is past its line's last byte`(
        mode: [String],
    ) {
        let source = """
            func main() {
                let line: [22 of UInt8] = .init(repeating: 65)
                writeStandardOutput(line, from: 22)
            }
            """
        #expect(run(source, options: mode) == CommandResult(
            exitCode: ProgramRuntime.panicExitCode, output: "",
            errors: "std/prelude.rayo:66:36: panic: index out of range\n",
        ))
    }
}
