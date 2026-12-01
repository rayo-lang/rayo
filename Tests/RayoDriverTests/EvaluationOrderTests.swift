import Testing
import RayoDriver

struct EvaluationOrderTests {
    // Each operand that reads `x` comes before one that changes it, which must not change the value already read.
    // Each case prints what it read, then `x` as the later operand left it.
    @Test(arguments: [["--debug"], ["--release"]])
    func `an operand's value is read before a later operand changes its place`(mode: [String]) {
        let source = """
            func main() {
                let c = true
                var x = 1
                print(x + unsafe {
                    x = 5
                    1
                })
                print(x)
                x = 1
                print(x + if c {
                    x = 5
                    1
                } else { 1 })
                print(x)
                x = 1
                print(x + bump(mutable x))
                print(x)
                x = 1
                print(add(x, unsafe {
                    x = 5
                    1
                }))
                print(x)
                x = 1
                let pair = [x, bump(mutable x)]
                print(pair[0])
                print(x)
                x = 1
                x += unsafe {
                    x = 5
                    x
                }
                print(x)
            }
            func bump(_ x: mutable &Int) -> Int {
                x += 1
                return 0
            }
            func add(_ a: Int, _ b: Int) -> Int { a + b }
            """
        #expect(run(source, options: mode) == CommandResult(
            exitCode: 0, output: "2\n5\n2\n5\n1\n2\n2\n5\n1\n2\n6\n", errors: "",
        ))
    }
}
