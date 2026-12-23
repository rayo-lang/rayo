import Testing
import RayoDriver

struct IfExpressionTests {
    @Test("a 'let' binds the value of the branch that runs, in debug and in release",
          arguments: [["--debug"], ["--release"]])
    func binds(mode: [String]) {
        let source = """
            func main() {
                pick(true)
                pick(false)
            }
            func pick(_ c: Bool) {
                let y = if c { 10 } else { 20 }
                print(y)
            }
            """
        #expect(run(source, options: mode) == CommandResult(exitCode: 0, output: "10\n20\n", errors: ""))
    }

    @Test(arguments: [["--debug"], ["--release"]])
    func `a function that declares a result returns the value of a body that is one if or unsafe block`(
        mode: [String],
    ) {
        let source = """
            func main() {
                let n = -7
                print(sign(n))
                print(sign(3))
                print(value(unsafe ptr(to: n)))
            }
            func sign(_ n: Int) -> Int { if n < 0 { -1 } else { 1 } }
            func value(_ p: *Int) -> Int { unsafe { copy p.pointee } }
            """
        #expect(run(source, options: mode) == CommandResult(exitCode: 0, output: "-1\n1\n-7\n", errors: ""))
    }
}
