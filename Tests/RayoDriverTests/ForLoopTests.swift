import Testing

private let modes = [["--debug"], ["--release"]]

/// What running `body`, as `main`'s, beside `declarations`, prints, in the build `mode` names.
private func output(of body: String, beside declarations: String = "", mode: [String]) -> CommandResult {
    run("func main() {\n\(body)\n}\n\(declarations)", options: mode)
}

/// A run that ends with 0 and prints `lines`, one to a line.
private func printing(_ lines: [Int]) -> CommandResult {
    CommandResult(exitCode: 0, output: lines.map { "\($0)\n" }.joined(), errors: "")
}

struct RangeLoopTests {
    @Test(arguments: modes)
    func `a loop goes over a range's integers in order, with its upper bound where the range is closed`(
        mode: [String],
    ) {
        let body = "for i in 0..<4 { print(i) }\nfor i in 1...4 { print(i * 10) }\nfor i in -2..<0 { print(i) }"
        #expect(output(of: body, mode: mode) == printing([0, 1, 2, 3, 10, 20, 30, 40, -2, -1]))
    }

    @Test(arguments: modes)
    func `a range whose lower bound is past its upper one runs no pass, and one that holds one integer runs one`(
        mode: [String],
    ) {
        let declarations = """
            func halfOpen(_ low: Int, _ high: Int) {
                for i in low..<high { print(i) }
            }
            func closed(_ low: Int, _ high: Int) {
                for i in low...high { print(i) }
            }
            """
        let body = "halfOpen(0, 0)\nhalfOpen(3, 1)\nclosed(1, 0)\nprint(9)\nclosed(2, 2)"
        #expect(output(of: body, beside: declarations, mode: mode) == printing([9, 2]))
    }

    @Test(arguments: modes)
    func `a loop reaches the greatest value of its type and ends, and one from the least value starts there`(
        mode: [String],
    ) {
        let body = """
            var passes = 0
            let top: UInt8 = 255
            for _ in 0...top { passes += 1 }
            print(passes)
            let high: Int8 = 127
            for i in 126...high { print(Int(i)) }
            let bottom: Int8 = -128
            for i in bottom..<-126 { print(Int(i)) }
            for i in 9223372036854775806...9223372036854775807 { print(i - 9223372036854775800) }
            for i in -9223372036854775808..<-9223372036854775806 { print(i + 9223372036854775807) }
            let most: UInt = 18446744073709551615
            for i in 18446744073709551614...most { print(i - 18446744073709551610) }
            """
        #expect(output(of: body, mode: mode) == printing([256, 126, 127, -128, -127, 6, 7, -1, 0, 4, 5]))
    }

    @Test(arguments: modes)
    func `each bound is evaluated once, the lower first, and a change in the body changes no pass`(mode: [String]) {
        let body = """
            for i in bound(1)..<bound(3) { print(i) }
            var n = 2
            for i in 0..<n + 1 {
                n = 0
                print(i + n)
            }
            """
        let declarations = "func bound(_ n: Int) -> Int {\nprint(n * 100)\nreturn n\n}"
        #expect(output(of: body, beside: declarations, mode: mode) == printing([100, 300, 1, 2, 0, 1, 2]))
    }

    @Test(arguments: modes)
    func `the lower bound is read before the upper one changes the place it was read from`(mode: [String]) {
        let body = "var n = 1\nfor i in n...grown(mutable n) { print(i) }"
        let declarations = "func grown(_ n: mutable &Int) -> Int {\nn += 2\nreturn n\n}"
        #expect(output(of: body, beside: declarations, mode: mode) == printing([1, 2, 3]))
    }

    @Test(arguments: modes)
    func `a 'where' skips the passes it fails for, and 'continue' and 'break' act on the innermost loop`(
        mode: [String],
    ) {
        let body = """
            for i in 0...6 where i % 2 == 0 {
                if i == 2 { continue }
                print(i)
            }
            for i in 0..<3 {
                for j in 0..<5 {
                    if j == 1 { continue }
                    if j == 3 { break }
                    print(i * 10 + j)
                }
            }
            print(firstPair(over: 5))
            """
        let declarations = """
            func firstPair(over limit: Int) -> Int {
                for i in 0..<9 {
                    for j in 0...9 where i + j > limit { return i * 100 + j }
                }
                return -1
            }
            """
        let expected = [0, 4, 6, 0, 2, 10, 12, 20, 22, 6]
        #expect(output(of: body, beside: declarations, mode: mode) == printing(expected))
    }
}
