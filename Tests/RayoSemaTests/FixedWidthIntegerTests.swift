import Testing
import RayoDiagnostics

struct FixedWidthIntegerTests {
    @Test(arguments: [
        ("Int8", "-129", "128"),
        ("Int16", "-32769", "32768"),
        ("Int32", "-2147483649", "2147483648"),
        ("Int64", "-9223372036854775809", "9223372036854775808"),
        ("UInt8", "-1", "256"),
        ("UInt16", "-1", "65536"),
        ("UInt32", "-1", "4294967296"),
    ])
    func `a literal one past either end of a fixed-width type doesn't fit in it`(
        type: String, belowMinimum: String, aboveMaximum: String,
    ) {
        let body = "let a: \(type) = \(belowMinimum)\nlet b: \(type) = \(aboveMaximum)"
        let (codes, covered) = codesAndCoverage(inMain: body)
        #expect(codes == [.literalDoesntFit(type: .named(type)), .literalDoesntFit(type: .named(type))])
        #expect(covered == [belowMinimum, aboveMaximum])
    }

    @Test func `a literal past UInt64's maximum doesn't fit in 64 bits, and a negative one doesn't fit in a UInt64`() {
        let (codes, covered) = codesAndCoverage(inMain: "let a: UInt64 = -1\nlet b: UInt64 = 18446744073709551616")
        #expect(codes == [.literalDoesntFit(type: "UInt64"), .literalExceeds64Bits])
        #expect(covered == ["-1", "18446744073709551616"])
    }

    @Test func `an error for a literal names the fixed-width type it doesn't fit`() {
        #expect(ErrorCode.literalDoesntFit(type: "Int8").message == "the literal doesn't fit in an Int8")
        #expect(ErrorCode.literalDoesntFit(type: "UInt8").message == "the literal doesn't fit in a UInt8")
    }

    @Test(arguments: ["UInt8", "UInt16", "UInt32", "UInt64"])
    func `'-' on an unsigned fixed-width integer is reported, since it needs a signed operand`(type: String) {
        let (codes, covered) = codesAndCoverage(inMain: "let u: \(type) = 5\nlet v = -u")
        #expect(codes == [.signedOperand(op: "-", found: .named(type))])
        #expect(covered == ["-u"])
        #expect(ErrorCode.signedOperand(op: "-", found: .named(type)).message ==
            "'-' needs a signed operand, found \(type)")
    }

    @Test(arguments: ["Int8", "Int16", "Int32", "Int64"])
    func `'-' negates a signed fixed-width integer`(type: String) {
        #expect(errors(mainSource("let i: \(type) = 5\nlet v = -i\nprint(Int(v))")) == [])
    }
}
