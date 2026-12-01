import Testing
import RayoDriver

struct FixedWidthIntegerTests {
    // Each local holds its type's smallest or largest value, and prints it through the conversion to `Int` or `UInt`
    // that holds every value of its type.
    @Test(arguments: [
        ("Int8", "-128", "127", "Int"),
        ("Int16", "-32768", "32767", "Int"),
        ("Int32", "-2147483648", "2147483647", "Int"),
        ("Int64", "-9223372036854775808", "9223372036854775807", "Int"),
        ("UInt8", "0", "255", "UInt"),
        ("UInt16", "0", "65535", "UInt"),
        ("UInt32", "0", "4294967295", "UInt"),
        ("UInt64", "0", "18446744073709551615", "UInt"),
    ], [["--debug"], ["--release"]])
    func `each fixed-width type holds a literal at its minimum and at its maximum`(
        limits: (type: String, minimum: String, maximum: String, printedAs: String), mode: [String],
    ) {
        let source = """
            func main() {
                let low: \(limits.type) = \(limits.minimum)
                let high: \(limits.type) = \(limits.maximum)
                print(\(limits.printedAs)(low))
                print(\(limits.printedAs)(high))
            }
            """
        #expect(run(source, options: mode) == CommandResult(
            exitCode: 0, output: "\(limits.minimum)\n\(limits.maximum)\n", errors: "",
        ))
    }

    @Test(arguments: [
        ("let a: Int8 = 128\nprint(Int(a))", "2:15: error[E0217]: the literal doesn't fit in an Int8"),
        ("let b: UInt8 = -1\nprint(UInt(b))", "2:16: error[E0217]: the literal doesn't fit in a UInt8"),
        ("let u8: UInt8 = 5\nlet v = -u8", "3:9: error[E0259]: '-' needs a signed operand, found UInt8"),
    ])
    func `a literal past either end of its type, and '-' on an unsigned integer, fail to build`(
        body: String, error: String,
    ) {
        #expect(run("func main() {\n\(body)\n}") == CommandResult(
            exitCode: 1, output: "", errors: "main.rayo:\(error)\n",
        ))
    }

    // The operands come from parameters, so a release build can't fold the operations away.
    @Test(arguments: [["--debug"], ["--release"]])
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

    @Test(arguments: [["--debug"], ["--release"]])
    func `dividing an Int32 by zero panics in every build`(mode: [String]) {
        let source = "func main() {\nlet z: Int32 = 0\nprint(Int(Int32(1) / z))\n}"
        #expect(panic(in: run(source, options: mode)) == Panic(reason: "division by zero"))
    }

    // `e.level`, an Int16, is read into a local, and `mask`, a UInt32, is passed to an owning parameter. The struct and
    // both locals are used after.
    @Test(arguments: [["--debug"], ["--release"]])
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
    @Test(arguments: [["--debug"], ["--release"]])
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
