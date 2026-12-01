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
    func `UInt32 widens to UInt and to Int, and Int32 to Int`(mode: [String]) {
        let source = """
            func main() {
                let u: UInt32 = 4294967295
                let i: Int32 = -2147483648
                let a: UInt = u
                let b: Int = u
                let c: Int = i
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
                print(i16 + i32)
                print(x32)
                print(u8 < minusOne)
                print(u8 > minusOne)
            }
            """
        #expect(run(source, options: mode) == CommandResult(
            exitCode: 0, output: "70000\n70000\nfalse\ntrue\n", errors: "",
        ))
    }

    @Test(arguments: [["--debug"], ["--release"]])
    func `'print' of a signed fixed-width integer widens it to an Int`(mode: [String]) {
        let source = "func main() {\nlet i16: Int16 = -32768\nprint(i16)\n}"
        #expect(run(source, options: mode) == CommandResult(exitCode: 0, output: "-32768\n", errors: ""))
    }
}
