import RayoCheckedModule
import RayoDiagnostics
import Testing

/// The name of each integer type.
private let integers = ScalarType.prelude.filter(\.isInteger).map(\.name)

/// Functions that each borrow a place of one type, which a place of any other type doesn't fit.
private let typed = """
    func isInt(_ x: &Int) {}
    func isFloat(_ x: &Float) {}
    func isDouble(_ x: &Double) {}
    """

/// The errors of a `main` that declares a local of each kind of number, and runs `body`.
private func errors(withLocals body: borrowing String) -> [ErrorCode] {
    errors("""
        func main() {
            let f: Float = 1.5
            let d = 2.5
            let i = 3
            let n: Int16 = 4
            \(copy body)
        }
        \(typed)
        """)
}

struct FloatConversionTests {
    @Test(arguments: integers, ["Float", "Double"])
    func `every integer type converts to a float type and back`(integer: String, float: String) {
        let body = """
            let whole: \(integer) = 5
            let converted = \(float)(whole)
            is\(float)(converted)
            var back = \(integer)(converted)
            back = whole
            """
        #expect(errors(withLocals: body) == [])
    }

    @Test func `the float types convert to each other, and each to itself`() {
        let body = "let a = Double(f)\nisDouble(a)\nlet b = Float(d)\nisFloat(b)\nlet c = Float(f)\nisFloat(c)"
        #expect(errors(withLocals: body) == [])
    }

    @Test(arguments: ["0", "1.5", "-2", "(-0.5)", "1e30", "16777217"])
    func `a float type's name around a literal makes it a value of the type`(literal: String) {
        #expect(errors(withLocals: "let a = Float(\(literal))\nisFloat(a)") == [])
        #expect(errors(withLocals: "let a = Double(\(literal))\nisDouble(a)") == [])
    }

    @Test(arguments: [
        ("_ = Int(2.9)", ErrorCode.floatLiteralAsInteger(type: "Int")),
        ("_ = UInt8(-0.5)", .floatLiteralAsInteger(type: "UInt8")),
        ("_ = Float(1e39)", .literalDoesntFit(type: "Float")),
    ])
    func `a literal that the named type can't hold is reported as one where the type is expected`(
        statement: String,
        expected: ErrorCode,
    ) {
        #expect(errors(withLocals: statement) == [expected])
    }

    @Test(arguments: ["Float", "Double"])
    func `a Bool converts to no float type`(type: String) {
        let expected = ErrorCode.noMatchingFunction(name: type, arguments: "Bool")
        #expect(errors(withLocals: "_ = \(type)(true)") == [expected])
        #expect(errors(withLocals: "let b = true\n_ = \(type)(b)") == [expected])
    }

    @Test(arguments: [
        ("let x: Double = f", "Float", "Double"), ("let x: Float = d", "Double", "Float"),
        ("let x: Float = i", "Int", "Float"), ("let x: Double = i", "Int", "Double"),
        ("let x: Double = n", "Int16", "Double"), ("let x: Int = d", "Double", "Int"),
    ] as [(String, TypeName, TypeName)])
    func `a number where another number type is expected names the conversion to write`(
        statement: String,
        found: TypeName,
        expected: TypeName,
    ) {
        let error = ErrorCode.numberDoesntWiden(found: found, expected: expected)
        #expect(errors(withLocals: statement) == [error])
        #expect(error.message.contains("write '\(expected)(…)' to convert it"))
    }
}
