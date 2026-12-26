import RayoCheckedModule
import RayoDiagnostics
import RayoSema
import RayoSemaTestSupport
import RayoSyntaxTestSupport
import Testing

/// Functions that each borrow a place of one type, which a place of any other type doesn't fit.
private let typed = """
    func isInt(_ x: &Int) {}
    func isFloat(_ x: &Float) {}
    func isDouble(_ x: &Double) {}
    func areDoubles(_ x: &[2 of Double]) {}
    func areNested(_ x: &[2 of [1 of Double]]) {}
    """

/// The errors of a `main` that runs `body` beside `typed` and `declarations`.
private func errors(inMain body: String, beside declarations: String = "") -> [ErrorCode] {
    errors("func main() {\n\(body)\n}\n\(typed)\n\(declarations)")
}

/// The float literals that the checked program of a `main` that runs `body` holds, in source order, each in the fewest
/// digits that give its value.
private func checkedFloats(inMain body: String) throws -> [String] {
    // Check the program, which has no errors.
    let (file, syntaxErrors) = parseSource(mainSource(body))
    try #require(syntaxErrors.isEmpty, "\(syntaxErrors)")
    let (program, checkErrors) = Checker.check(.init([file]), seeing: .init([emptyPrelude], named: .std), for: .host)
    try #require(checkErrors.isEmpty, "\(checkErrors)")

    // Its text gives each float literal after the word `float`.
    let text = CheckedPrinter.text(of: program.withoutUnreachedFunctions())
    return text.matches(of: #/\bfloat (\S+):/#).map { String($0.output.1) }
}

/// 2 to the power of 64, and the values that one and two units in the last place of a `Float` add to it.
private let floatsFrom2To64 = (0...2).map { units in
    "\(Float(bitPattern: 0x5F80_0000 + UInt32(units)))"
}
/// 2 to the power of 64, and the values that one and two units in the last place of a `Double` add to it.
private let doublesFrom2To64 = (0...2).map { units in
    "\(Double(bitPattern: 0x43F0_0000_0000_0000 + UInt64(units)))"
}

/// Integer literals past 64 bits that write one value in decimal, hexadecimal, octal and binary.
private struct WideLiteral: Sendable {
    /// The float type the literals become.
    let type: String
    /// How many units in the last place above 2 to the power of 64 the value rounds to.
    let unitsAdded: Int
    let spellings: [String]

    init(_ type: String, _ unitsAdded: Int, _ spellings: String...) {
        self.type = type
        self.unitsAdded = unitsAdded
        self.spellings = spellings
    }
}

private let wideLiterals = [
    // 2 to the power of 64, which both types hold.
    WideLiteral(
        "Float",
        0,
        "18446744073709551616",
        "0x10000000000000000",
        "0o2000000000000000000000",
        "0b10000000000000000000000000000000000000000000000000000000000000000",
    ),
    // Halfway between two Floats, which rounds to the even one, and one more, which rounds up.
    WideLiteral(
        "Float",
        0,
        "18446745173221179392",
        "0x10000010000000000",
        "0o2000000020000000000000",
        "0b10000000000000000000000010000000000000000000000000000000000000000",
    ),
    WideLiteral(
        "Float",
        1,
        "18446745173221179393",
        "0x10000010000000001",
        "0o2000000020000000000001",
        "0b10000000000000000000000010000000000000000000000000000000000000001",
    ),
    // One less than halfway to the next Float, which rounds down, and halfway, which rounds to the even one.
    WideLiteral(
        "Float",
        1,
        "18446747372244434943",
        "0x1000002ffffffffff",
        "0o2000000057777777777777",
        "0b10000000000000000000000101111111111111111111111111111111111111111",
    ),
    WideLiteral(
        "Float",
        2,
        "18446747372244434944",
        "0x10000030000000000",
        "0o2000000060000000000000",
        "0b10000000000000000000000110000000000000000000000000000000000000000",
    ),
    // The same values of a Double.
    WideLiteral(
        "Double",
        0,
        "18446744073709551616",
        "0x10000000000000000",
        "0o2000000000000000000000",
        "0b10000000000000000000000000000000000000000000000000000000000000000",
    ),
    WideLiteral(
        "Double",
        0,
        "18446744073709553664",
        "0x10000000000000800",
        "0o2000000000000000004000",
        "0b10000000000000000000000000000000000000000000000000000100000000000",
    ),
    WideLiteral(
        "Double",
        1,
        "18446744073709553665",
        "0x10000000000000801",
        "0o2000000000000000004001",
        "0b10000000000000000000000000000000000000000000000000000100000000001",
    ),
    WideLiteral(
        "Double",
        1,
        "18446744073709557759",
        "0x100000000000017ff",
        "0o2000000000000000013777",
        "0b10000000000000000000000000000000000000000000000000001011111111111",
    ),
    WideLiteral(
        "Double",
        2,
        "18446744073709557760",
        "0x10000000000001800",
        "0o2000000000000000014000",
        "0b10000000000000000000000000000000000000000000000000001100000000000",
    ),
]

struct FloatLiteralTests {
    @Test(arguments: [
        ("0.5", "isDouble"), ("1e3", "isDouble"), ("-2.5", "isDouble"), ("(0.5)", "isDouble"), ("1", "isInt"),
        ("[1, 2.5]", "areDoubles"), ("[2.5, 1]", "areDoubles"), ("[[1], [2.5]]", "areNested"),
        ("if true { 1 } else { 2.5 }", "isDouble"),
    ])
    func `a literal with no context is a Double where a float literal is part of it`(literal: String, check: String) {
        #expect(errors(inMain: "let x = \(literal)\n\(check)(x)") == [])
    }

    @Test(arguments: ["Float", "Double"], ["1.5", "2", "-0.5", "-0", "18446744073709551615"])
    func `a number literal takes a float type from its position`(type: String, literal: String) {
        let body = """
            let annotated: \(type) = \(literal)
            is\(type)(annotated)
            var assigned: \(type)
            assigned = \(literal)
            is\(type)(assigned)
            take(\(literal))
            _ = make()
            _ = Pair(a: \(literal), b: \(literal))
            _ = Shape.circle(\(literal))
            let elements: [2 of \(type)] = [\(literal), \(literal)]
            is\(type)(elements[0])
            let filled: [2 of \(type)] = .init(repeating: \(literal))
            is\(type)(filled[1])
            """
        let declarations = """
            func take(_ x: \(type)) {}
            func make() -> \(type) { \(literal) }
            struct Pair(var a: \(type), let b: \(type))
            enum Shape { case circle(\(type)), none }
            """
        #expect(errors(inMain: body, beside: declarations) == [])
    }

    @Test(arguments: [
        ("let n: Int = 1.0", ErrorCode.floatLiteralAsInteger(type: "Int"), "1.0"),
        ("let n: UInt8 = -1.5", .floatLiteralAsInteger(type: "UInt8"), "-1.5"),
        ("let n: Int = 1 + 2.5", .floatLiteralAsInteger(type: "Int"), "2.5"),
        ("let n: [2 of Int] = [1, 2.5]", .floatLiteralAsInteger(type: "Int"), "2.5"),
        ("let a = [1, 2]\nisInt(a[1.0])", .floatLiteralAsInteger(type: "UInt"), "1.0"),
        ("let b: Bool = 0.5", .typeMismatch(expected: "Bool", found: "Double"), "0.5"),
        ("let f: Float = 1e39", .literalDoesntFit(type: "Float"), "1e39"),
        ("let f: Float = -1e39", .literalDoesntFit(type: "Float"), "-1e39"),
        ("let d: Double = 1e309", .literalDoesntFit(type: "Double"), "1e309"),
        ("let d = 1e309", .literalDoesntFit(type: "Double"), "1e309"),
        ("let d = 0x1.8", .noSuchField(type: "Int", field: "8"), "8"),
    ])
    func `a float literal is no integer, and fits a float type where it doesn't round to infinity`(
        body: String,
        expected: ErrorCode,
        covered: String,
    ) {
        let source = "func main() {\n\(body)\n}\n\(typed)"
        let reported = diagnostics(source)
        #expect(reported.map(\.code) == [expected])
        #expect(coveredText(reported, in: source) == [covered])
    }

    @Test(arguments: ["let d = 1e39", "let f: Float = 3.4028235e38", "let f: Float = 1e-60", "let d = 1e-400"])
    func `a literal that its type can hold or that rounds to 0 is no error`(body: String) {
        #expect(errors(inMain: body) == [])
    }

    @Test(arguments: wideLiterals)
    private func `an integer literal past 64 bits is rounded once to its float type, in every base`(
        literal: WideLiteral,
    ) throws {
        let expected = (literal.type == "Float" ? floatsFrom2To64 : doublesFrom2To64)[literal.unitsAdded]
        for spelling in literal.spellings {
            #expect(try checkedFloats(inMain: "let x: \(literal.type) = \(spelling)") == [expected], "\(spelling)")
            #expect(try checkedFloats(inMain: "let x: \(literal.type) = -\(spelling)") == ["-\(expected)"])
        }
    }

    // The least value that rounds to infinity lies halfway between a type's greatest value and the next power of two.
    @Test(arguments: [
        ("Float", "340282356779733661637539395458142568447", "340282356779733661637539395458142568448"),
        ("Float", "0xFFFFFF7FFFFFFFFFFFFFFFFFFFFFFFFF", "0xFFFFFF80000000000000000000000000"),
        (
            "Double",
            "0xFFFFFFFFFFFFFB\(String(repeating: "F", count: 242))",
            "0xFFFFFFFFFFFFFC\(String(repeating: "0", count: 242))"
        ),
        ("Double", "1\(String(repeating: "0", count: 308))", "1\(String(repeating: "0", count: 309))"),
    ])
    func `an integer literal that would round to infinity doesn't fit its float type, and one below that does`(
        type: String,
        fitting: String,
        tooLarge: String,
    ) {
        #expect(errors(inMain: "let x: \(type) = \(fitting)\nlet y: \(type) = -\(fitting)") == [])
        for literal in [tooLarge, "-\(tooLarge)"] {
            let (codes, covered) = codesAndCoverage(inMain: "let x: \(type) = \(literal)")
            #expect(codes == [.literalDoesntFit(type: .named(type))])
            #expect(covered == [literal])
        }
    }

    // Swift reads no number from a text this long, so the zeros have to go before it reads the digits.
    @Test(arguments: ["18446744073709551616", "0x10000000000000000"])
    func `zeros in front of an integer literal past 64 bits add nothing to it, however many there are`(
        literal: String,
    ) throws {
        let prefix = literal.hasPrefix("0x") ? "0x" : ""
        let padded = prefix + String(repeating: "0", count: 20_000) + literal.dropFirst(prefix.count)
        #expect(try checkedFloats(inMain: "let x: Double = \(padded)") == [doublesFrom2To64[0]])
    }

    @Test func `an integer literal past 64 bits becomes a Double beside a float literal`() throws {
        let expected = ["1.5", "1e+20"]
        #expect(try checkedFloats(inMain: "let x = 1.5 * 100000000000000000000") == expected)
        #expect(try checkedFloats(inMain: "let x = [1.5, 100000000000000000000]") == expected)
    }

    @Test func `a float literal picks the overload that takes a Double, and an integer literal the one for an Int`() {
        let overloads = """
            func f(_ x: Float) -> Bool { true }
            func f(_ x: Double) -> Int8 { 1 }
            func f(_ x: Int) -> Int16 { 1 }
            func isInt8(_ x: &Int8) {}
            func isInt16(_ x: &Int16) {}
            """
        let body = "let a = f(1.5)\nisInt8(a)\nlet b = f(1)\nisInt16(b)\nlet x: Float = 1\nlet c = f(x)\nif c {}"
        #expect(errors(inMain: body, beside: overloads) == [])
    }

    @Test func `array literals of two counts are reported by their count alone, whichever numbers they hold`() {
        #expect(errors(inMain: "let m = [[1, 2], [3, 4.5, 6]]").count == 1)
    }

    @Test func `no 'print' takes a float`() {
        #expect(codesAndCoverage(inMain: "print(1.5)").codes.count == 1)
        #expect(errorLines(inMain: "let x: Float = 2\nprint(x)") == [
            "3:1: error[E0231]: no 'print' takes the arguments (Float)",
        ])
    }

    @Test(arguments: [".circle(0.5)", ".circle(-0.5)", ".circle(1)", ".count(1.5)"])
    func `a pattern compares no float`(pattern: String) {
        let source = "when Shape.circle(1.5) { \(pattern) {} else {} }"
        let shape = "enum Shape { case circle(Float), count(Int) }"
        #expect(errors(inMain: source, beside: shape) == [.floatPattern])
        #expect(ErrorCode.floatPattern.message.contains("an integer or a Bool literal"))
    }

    @Test(arguments: [("0..<x", "Double"), ("x...2", "Double"), ("0..<2.5", "Double"), ("f...2", "Float")])
    func `a range's bound that is a float is reported by its type`(range: String, type: String) {
        let codes = errors(inMain: "let x = 0.5\nisDouble(x)\nlet f: Float = 1\nisFloat(f)\nfor _ in \(range) {}")
        #expect(codes.count == 1)
        #expect(codes.first?.message.contains(type) == true)
    }
}
