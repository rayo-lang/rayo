import Testing
import RayoDriver

struct CIntegerAliasTests {
    // A CInt is an Int32 on every host, and a CSize a UInt64, so each passes to the other's type with no conversion.
    @Test(arguments: [["--debug"], ["--release"]])
    func `a program that names C's integer aliases builds for the host and runs`(mode: [String]) {
        let source = """
            func main() {
                let a: CInt = -5
                let b: Int32 = a
                let size: CSize = 18446744073709551615
                let n: UInt64 = size
                print(Int(b))
                print(UInt(n))
            }
            """
        #expect(run(source, options: mode) == CommandResult(
            exitCode: 0, output: "-5\n18446744073709551615\n", errors: "",
        ))
    }
}
