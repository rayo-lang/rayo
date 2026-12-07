import Testing
import RayoDriver
import RayoRuntime

struct ExternFunctionTests {
    // `abs` returns a CInt, which `print` takes once it is converted to an Int.
    @Test(arguments: [["--debug"], ["--release"]])
    func `a program calls the C library's 'abs' and prints what it returns`(mode: [String]) {
        let source = """
            extern(c) func abs(_ x: CInt) -> CInt
            func main() {
                print(Int(unsafe abs(-7)))
            }
            """
        #expect(run(source, options: mode) == CommandResult(exitCode: 0, output: "7\n", errors: ""))
    }

    @Test(arguments: [["--debug"], ["--release"]])
    func `'strlen' counts the bytes of a C string that a pointer to a CChar array's first element points to`(
        mode: [String],
    ) {
        let source = """
            extern(c) func strlen(_ s: *CChar) -> UInt
            func main() {
                let hello: [6 of CChar] = [104, 101, 108, 108, 111, 0]
                print(unsafe strlen(ptr(to: hello[0])))
            }
            """
        #expect(run(source, options: mode) == CommandResult(exitCode: 0, output: "5\n", errors: ""))
    }

    @Test(arguments: [["--debug"], ["--release"]])
    func `'memcpy' copies one array into another, and returns the pointer to the copy`(mode: [String]) {
        let source = """
            extern(c) func memcpy(_ to: *UInt8, _ from: *UInt8, _ count: UInt) -> *UInt8
            func main() {
                let from: [8 of UInt8] = [1, 2, 3, 4, 5, 6, 7, 8]
                var to: [8 of UInt8] = [0, 0, 0, 0, 0, 0, 0, 0]
                let destination = unsafe ptr(to: mutable to[0])
                let copied = unsafe memcpy(destination, ptr(to: from[0]), 8)
                print(copied == destination)
                print(Int(to[0]))
                print(Int(to[7]))
            }
            """
        #expect(run(source, options: mode) == CommandResult(exitCode: 0, output: "true\n1\n8\n", errors: ""))
    }

    @Test(arguments: [["--debug"], ["--release"]])
    func `a call of a C function with no result compiles and runs`(mode: [String]) {
        let source = """
            extern(c) func srand(_ seed: CUInt)
            func main() {
                unsafe srand(7)
                print(true)
            }
            """
        #expect(run(source, options: mode) == CommandResult(exitCode: 0, output: "true\n", errors: ""))
    }

    #if !os(Windows)
    // std's prelude declares POSIX's `write` with these types, and `print` writes through it, so the two are one C
    // function. Windows' C runtime writes through `_write`, which std declares in its place.
    @Test(arguments: [["--debug"], ["--release"]])
    func `a program writes through its own 'write', which std's prelude declares too, and prints beside it`(
        mode: [String],
    ) {
        let source = """
            extern(c) func write(_ fd: CInt, _ bytes: *UInt8, _ count: UInt) -> Int
            func main() {
                print(1)
                let bytes: [2 of UInt8] = [50, 10]
                print(unsafe write(1, ptr(to: bytes[0]), 2))
            }
            """
        #expect(run(source, options: mode) == CommandResult(exitCode: 0, output: "1\n2\n2\n", errors: ""))
    }
    #endif

    // The C library holds back what `putchar` writes to a file until its buffer fills or the program exits, while
    // the panic's report is written at once, so only one file that takes both streams shows which came first.
    @Test(arguments: [["--debug"], ["--release"]])
    func `what a program wrote through C's buffered output comes before a panic's report`(mode: [String]) throws {
        let source = """
            extern(c) func putchar(_ character: CInt) -> CInt
            func main() {
                _ = unsafe putchar(65)
                _ = unsafe putchar(10)
                let zero = 0
                print(1 / zero)
            }
            """
        let result = try withTemporaryDirectory { directory in
            _ = try save(source, as: "main.rayo", in: directory)
            return rayoWritingToOneFile(["run"] + mode + ["main.rayo"], in: directory)
        }
        #expect(result.exitCode == ProgramRuntime.panicExitCode)
        #expect(result.written == "A\nmain.rayo:6:11: panic: division by zero\n")
    }

    @Test func `a C function that no library the program links defines fails the link, which 'rayo' reports`() {
        let source = """
            extern(c) func rayo_undefined_c_function() -> CInt
            func main() {
                print(Int(unsafe rayo_undefined_c_function()))
            }
            """
        let result = run(source)
        #expect(result.exitCode == 1)
        #expect(result.output == "")
        #expect(result.errors.hasPrefix("rayo: clang failed:\n"))
        #expect(result.errors.contains("rayo_undefined_c_function"))
    }
}
