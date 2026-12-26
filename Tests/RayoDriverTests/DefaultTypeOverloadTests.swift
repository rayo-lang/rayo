import Testing

struct DefaultTypeOverloadTests {
    // Each overload prints what tells it apart: the Int one its argument, the UInt one half of it, so a
    // call's output names the overload it ran.
    @Test(arguments: [["--debug"], ["--release"]])
    func `a call runs the overload its argument picks, an untyped number's default type where both hold it`(
        mode: [String],
    ) {
        let source = """
            func main() {
                f(7)
                f(1 + 2)
                f(-1)
                f(18446744073709551615)
                let u: UInt = 4
                f(u)
            }
            func f(_ i: Int) { print(i) }
            func f(_ u: UInt) { print(u / 2) }
            """
        #expect(run(source, options: mode) == CommandResult(
            exitCode: 0, output: "7\n3\n-1\n9223372036854775807\n2\n", errors: "",
        ))
    }

    @Test func `a remainder of literals runs the overload of integers beside one of floats`() {
        let source = """
            func one(_ x: Double) -> Int { _ = x; return 1 }
            func one(_ x: Int8) -> Int { _ = x; return 2 }
            func main() {
                print(one(5 % 2))
                print(one(-(5 % 2)))
            }
            """
        #expect(run(source) == CommandResult(exitCode: 0, output: "2\n2\n", errors: ""))
    }
}
