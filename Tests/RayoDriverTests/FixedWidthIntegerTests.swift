import Testing
import RayoDriver

/// The build modes a program that panics nowhere runs in alike.
private let bothModes = [["--debug"], ["--release"]]

struct FixedWidthIntegerTests {
    // Each local holds its type's smallest or largest value, and prints it through the conversion to `Int` or `UInt`
    // that holds it.
    @Test(arguments: bothModes)
    func `each fixed-width type holds a literal at its minimum and at its maximum`(mode: [String]) {
        let source = """
            func main() {
                let a: Int8 = -128
                let b: Int8 = 127
                let c: Int16 = -32768
                let d: Int16 = 32767
                let e: Int32 = -2147483648
                let f: Int32 = 2147483647
                let g: Int64 = -9223372036854775808
                let h: Int64 = 9223372036854775807
                let i: UInt8 = 0
                let j: UInt8 = 255
                let k: UInt16 = 0
                let l: UInt16 = 65535
                let m: UInt32 = 0
                let n: UInt32 = 4294967295
                let o: UInt64 = 0
                let p: UInt64 = 18446744073709551615
                print(Int(a))
                print(Int(b))
                print(Int(c))
                print(Int(d))
                print(Int(e))
                print(Int(f))
                print(Int(g))
                print(Int(h))
                print(UInt(i))
                print(UInt(j))
                print(UInt(k))
                print(UInt(l))
                print(UInt(m))
                print(UInt(n))
                print(UInt(o))
                print(UInt(p))
            }
            """
        let expected = """
            -128
            127
            -32768
            32767
            -2147483648
            2147483647
            -9223372036854775808
            9223372036854775807
            0
            255
            0
            65535
            0
            4294967295
            0
            18446744073709551615

            """
        #expect(run(source, options: mode) == CommandResult(exitCode: 0, output: expected, errors: ""))
    }

    // The operands come from parameters, so a release build can't fold the operations away.
    @Test(arguments: bothModes)
    func `arithmetic and orderings follow each type's signedness`(mode: [String]) {
        let source = """
            func main() {
                signed(-7, 2)
                unsigned(200, 3, 100)
            }
            func signed(_ x: Int8, _ y: Int8) {
                print(Int(x / y))
                print(Int(x % y))
                print(x < y)
            }
            func unsigned(_ x: UInt8, _ y: UInt8, _ z: UInt8) {
                print(UInt(x / y))
                print(x > z)
            }
            """
        #expect(run(source, options: mode) == CommandResult(
            exitCode: 0, output: "-3\n-1\ntrue\n66\ntrue\n", errors: "",
        ))
    }

    @Test(arguments: [
        ("var x: Int8 = 127\nx += 1\nprint(Int(x))", "-128\n"),
        ("var u: UInt16 = 0\nu -= 1\nprint(UInt(u))", "65535\n"),
    ])
    func `overflow panics in a debug build and wraps in a release build`(body: String, wrapped: String) {
        let source = "func main() {\n\(body)\n}"
        #expect(panic(in: run(source, options: ["--debug"])) == Panic(reason: "integer overflow"))
        #expect(run(source, options: ["--release"]) == CommandResult(exitCode: 0, output: wrapped, errors: ""))
    }

    @Test(arguments: bothModes)
    func `dividing an Int32 by zero panics in every build`(mode: [String]) {
        let source = "func main() {\nlet z: Int32 = 0\nprint(Int(Int32(1) / z))\n}"
        #expect(panic(in: run(source, options: mode)) == Panic(reason: "division by zero"))
    }

    // `level` is read into a local and passed to an owning parameter, and the struct and the local are used after.
    @Test(arguments: bothModes)
    func `a fixed-width integer is copied implicitly, and its place stays usable`(mode: [String]) {
        let source = """
            func main() {
                let e = Enemy(level: 3, mask: 7)
                let n = e.level
                let mask: UInt32 = 9
                print(Int(spent(mask)))
                print(Int(n))
                print(Int(e.level))
                print(UInt(e.mask))
                print(UInt(mask))
            }
            func spent(_ mask: UInt32) -> UInt32 {
                mask += 1
                return mask
            }
            struct Enemy(var level: Int16, var mask: UInt32)
            """
        #expect(run(source, options: mode) == CommandResult(
            exitCode: 0, output: "10\n3\n3\n7\n9\n", errors: "",
        ))
    }

    @Test(arguments: [
        ("let x = 300\nprint(Int(Int8(x)))", "44\n"),
        ("let i = -1\nprint(UInt(UInt16(i)))", "65535\n"),
    ])
    func `a conversion that loses the value panics in a debug build and keeps its low bits in a release build`(
        body: String, kept: String,
    ) {
        let source = "func main() {\n\(body)\n}"
        #expect(panic(in: run(source, options: ["--debug"])) == Panic(reason: "integer overflow"))
        #expect(run(source, options: ["--release"]) == CommandResult(exitCode: 0, output: kept, errors: ""))
    }

    // Int and Int64 hold the same values, so neither conversion panics, even at either end.
    @Test(arguments: bothModes)
    func `converting between Int and Int64 never panics`(mode: [String]) {
        let source = """
            func main() {
                let low = -9223372036854775808
                let high: Int64 = 9223372036854775807
                print(Int(Int64(low)))
                print(Int(high))
            }
            """
        #expect(run(source, options: mode) == CommandResult(
            exitCode: 0, output: "-9223372036854775808\n9223372036854775807\n", errors: "",
        ))
    }
}
