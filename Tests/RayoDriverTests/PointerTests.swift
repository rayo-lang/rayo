import Testing
import RayoDriver

struct PointerTests {
    @Test(arguments: [["--debug"], ["--release"]])
    func `a store through the pointer that 'ptr(to: mutable x)' gives changes 'x'`(mode: [String]) {
        let source = "func main() {\nvar x = 1\nunsafe {\nlet p = ptr(to: mutable x)\np.pointee = 5\n}\nprint(x)\n}"
        #expect(run(source, options: mode) == CommandResult(exitCode: 0, output: "5\n", errors: ""))
    }
}
