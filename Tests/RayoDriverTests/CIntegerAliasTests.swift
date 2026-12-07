import Testing
import RayoDriver

struct CIntegerAliasTests {
    // A CInt and a CLongLong are an Int32 and an Int64 on every host, so each passes to the other's type with no
    // conversion.
    @Test(arguments: [["--debug"], ["--release"]])
    func `a program that names C's integer aliases builds for the host and runs`(mode: [String]) {
        let source = """
            func main() {
                let a: CInt = -5
                let b: Int32 = a
                let long: CLongLong = 9223372036854775807
                let n: Int64 = long
                print(Int(b))
                print(Int(n))
            }
            """
        #expect(run(source, options: mode) == CommandResult(
            exitCode: 0, output: "-5\n9223372036854775807\n", errors: "",
        ))
    }

    @Test(arguments: [["--debug"], ["--release"]])
    func `a function whose parameters and result are C aliases builds and runs`(mode: [String]) {
        let source = """
            func main() {
                let x: Int32 = 4
                print(Int(sum(3, unsafe ptr(to: x))))
            }
            func sum(_ n: CInt, _ p: *CInt) -> CLongLong { CLongLong(n + unsafe p.pointee) }
            """
        #expect(run(source, options: mode) == CommandResult(exitCode: 0, output: "7\n", errors: ""))
    }
}
