import Testing
import RayoDriver

struct WideningTests {
    // `small` widens as a `let`'s value, an argument, a returned value, an assigned value and a field's value. The
    // values sit at the ends of their types, where a widening that dropped the sign or the top bit would show.
    @Test(arguments: [["--debug"], ["--release"]])
    func `an integer widens implicitly where a position expects a wider type, and keeps its value`(mode: [String]) {
        let source = """
            func main() {
                let small: Int8 = -1
                let byte: UInt8 = 200
                let a: Int32 = small
                var b: Int16
                b = byte
                let save = Save(hp: small, level: byte)
                print(Int(a))
                print(Int(b))
                print(Int(twice(small)))
                print(Int(widened(byte)))
                print(Int(save.hp))
                print(Int(save.level))
            }
            func twice(_ x: Int32) -> Int32 {
                return x + x
            }
            func widened(_ x: UInt8) -> Int16 {
                return x
            }
            struct Save(var hp: Int32, var level: Int16)
            """
        #expect(run(source, options: mode) == CommandResult(
            exitCode: 0, output: "-1\n200\n-2\n200\n-1\n200\n", errors: "",
        ))
    }

    @Test(arguments: [["--debug"], ["--release"]])
    func `a fixed-width integer becomes an Int or a UInt where the program writes the conversion`(mode: [String]) {
        let source = """
            func main() {
                let u: UInt32 = 4294967295
                let i: Int32 = -2147483648
                let a = UInt(u)
                let b = Int(u)
                let c = Int(i)
                print(a)
                print(b)
                print(c)
            }
            """
        #expect(run(source, options: mode) == CommandResult(
            exitCode: 0, output: "4294967295\n4294967295\n-2147483648\n", errors: "",
        ))
    }

    // The operands come from parameters, so a release build can't fold the operations away. `u8 < i32` compares 200
    // with -1 as Int32s, where a comparison of their bits as UInt8s would find -1's 255 the larger.
    @Test(arguments: [["--debug"], ["--release"]])
    func `operands of two widths meet at the wider`(mode: [String]) {
        let source = """
            func main() {
                meet(-30000, 100000, 200, -1)
            }
            func meet(_ i16: Int16, _ i32: Int32, _ u8: UInt8, _ minusOne: Int32) {
                var x32 = i32
                x32 += i16
                print(Int(i16 + i32))
                print(Int(x32))
                print(u8 < minusOne)
                print(u8 > minusOne)
            }
            """
        #expect(run(source, options: mode) == CommandResult(
            exitCode: 0, output: "70000\n70000\nfalse\ntrue\n", errors: "",
        ))
    }

    // A `let`, an argument and a return each narrow an Int32 to an Int16, and the rest cross into or out of Int and
    // UInt, which no integer widens to and which widen to none.
    @Test(arguments: [
        ("let i32: Int32 = 1\nlet x: Int16 = i32\nprint(Int(x))", "", "3:16", "Int32", "Int16"),
        ("let i32: Int32 = 1\ntakes(i32)", "func takes(_ x: Int16) { print(Int(x)) }", "3:7", "Int32", "Int16"),
        ("let i32: Int32 = 1\nprint(Int(gives(i32)))", "func gives(_ x: Int32) -> Int16 { return x }", "5:42",
         "Int32", "Int16"),
        ("let i = 1\nlet g: Int64 = i\nprint(Int(g))", "", "3:16", "Int", "Int64"),
        ("let g: Int64 = 1\nlet h: Int = g\nprint(h)", "", "3:14", "Int64", "Int"),
        ("let i16: Int16 = 1\nlet x: Int = i16\nprint(x)", "", "3:14", "Int16", "Int"),
    ])
    func `an integer that doesn't widen fails to build, with the conversion to write`(
        body: String, declaration: String, position: String, found: String, expected: String,
    ) {
        let source = "func main() {\n\(body)\n}\n\(declaration)"
        let error = "error[E0299]: an \(found) doesn't widen to an \(expected); write '\(expected)(…)' to convert it"
        #expect(run(source) == CommandResult(exitCode: 1, output: "", errors: "main.rayo:\(position): \(error)\n"))
    }

    @Test(arguments: [
        ("let u8: UInt8 = 1\nlet u: UInt = u8\nprint(u)",
         "3:15: error[E0299]: a UInt8 doesn't widen to a UInt; write 'UInt(…)' to convert it"),
        ("let u = UInt(1)\nlet w: UInt64 = u\nprint(UInt(w))",
         "3:17: error[E0299]: a UInt doesn't widen to a UInt64; write 'UInt64(…)' to convert it"),
    ])
    func `an unsigned integer doesn't widen into or out of UInt, and fails to build`(body: String, error: String) {
        #expect(run("func main() {\n\(body)\n}") == CommandResult(
            exitCode: 1, output: "", errors: "main.rayo:\(error)\n",
        ))
    }

    @Test(arguments: ["Int16", "UInt16"])
    func `'print' of a fixed-width integer fails to build, since no 'print' takes one`(type: String) {
        let source = "func main() {\nlet x: \(type) = 1\nprint(x)\n}"
        #expect(run(source) == CommandResult(
            exitCode: 1, output: "", errors: "main.rayo:3:1: error[E0231]: no 'print' takes the arguments (\(type))\n",
        ))
    }

    @Test func `a call that a lend fits in one overload and a widening in another fails to build`() {
        let source = "func main() {\nlet a: Int16 = 1\nf(a)\n}\nfunc f(_ x: &Int16) {}\nfunc f(_ x: Int32) { _ = x }"
        #expect(run(source) == CommandResult(
            exitCode: 1, output: "", errors: "main.rayo:3:1: error[E0260]: the call fits more than one 'f'\n",
        ))
    }

    @Test(arguments: [["--debug"], ["--release"]])
    func `a conversion of a reference's value calls the one from the value's own type`(mode: [String]) {
        let source = "func main() {\nlet a: Int16 = -5\nshow(a)\n}\nfunc show(_ x: &Int16) {\nprint(Int(Int32(x)))\n}"
        #expect(run(source, options: mode) == CommandResult(exitCode: 0, output: "-5\n", errors: ""))
    }

    @Test(arguments: [["--debug"], ["--release"]])
    func `'print' of a fixed-width integer converted to an Int prints its value`(mode: [String]) {
        let source = "func main() {\nlet i16: Int16 = -32768\nprint(Int(i16))\n}"
        #expect(run(source, options: mode) == CommandResult(exitCode: 0, output: "-32768\n", errors: ""))
    }
}
