import Testing
import RayoDriver
import RayoRuntime

struct AssertionTests {
    @Test func `a run goes on past a true assertion, and panics at a false one`() {
        let source = """
            func main() {
                assert(1 + 1 == 2)
                print(1)
                assert(2 > 3)
                print(2)
            }
            """
        #expect(run(source) == CommandResult(exitCode: ProgramRuntime.panicExitCode, output: "1\n",
                                             errors: "main.rayo:4:5: panic: assertion failed\n"))
    }

    @Test func `a run takes an assumption as given`() {
        #expect(output("assume(false)\nprint(3)") == "3\n")
    }

    @Test func `a run leaves out the program's laws`() {
        let source = """
            func main() {
                print(4)
            }

            law func neverHolds(x: Int) {
                assert(false)
            }
            """
        #expect(run(source) == CommandResult(exitCode: 0, output: "4\n", errors: ""))
    }
}
