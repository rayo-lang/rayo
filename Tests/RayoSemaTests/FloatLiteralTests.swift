import RayoDiagnostics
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

    @Test(arguments: [("f", ["f", "16777217", "1.5"]), ("d", ["d", "2", "0.5"])])
    func `no operator takes a float yet`(name: String, operands: [String]) {
        for operand in operands {
            for expression in ["\(operand) + \(name)", "\(name) == \(operand)", "\(operand) < \(name)", "-\(name)"] {
                let body = "let f: Float = 1\nlet d = 2.5\n_ = \(expression)"
                #expect(errors(inMain: body).count == 1)
            }
        }
    }

    @Test(arguments: ["0.5 + 1", "1 - 0.5", "-(0.5 + 1)", "1.5 % 2.0", "0.5 == 0.5", "0.5 < 0.5"])
    func `no operator takes float literals yet`(expression: String) {
        #expect(errors(inMain: "_ = \(expression)").count == 1)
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

    @Test(arguments: [("0..<x", "Double"), ("x...2", "Double"), ("0..<2.5", "Double")])
    func `a range's bound that is a float is reported by its type`(range: String, type: String) {
        let codes = errors(inMain: "let x = 0.5\nisDouble(x)\nfor _ in \(range) {}")
        #expect(codes.count == 1)
        #expect(codes.first?.message.contains(type) == true)
    }
}
