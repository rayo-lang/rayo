import Testing
import RayoDiagnostics

struct UIntTests {
    @Test(arguments: [
        "let u: UInt = 5\nprint(u)",
        "print(takes(5))",
        "print(gives())",
        "var u: UInt\nu = 18446744073709551615\nprint(u)",
        "let u: UInt = 1\nprint(u + 2)",
        "let u: UInt = 1\nprint(2 * u)",
        "let u: UInt = 1\nprint(u < 2)",
        "let u: UInt = 1\nprint(u == 18446744073709551615)",
        "let u: UInt = -(-(1))\nprint(u)",
        "let u: UInt = -0\nprint(u)",
        "let h = Hits(count: 3)\nprint(takes(copy h.count))",
        "var u: UInt = 1\nu += 2\nprint(u)",
        "let u: UInt = 1\nprint(u + (1 + 18446744073709551614))",
    ])
    func `a literal is a UInt where its position expects one`(body: String) {
        let source = mainSource(body) + """

            struct Hits(var count: UInt)
            func takes(_ u: UInt) -> UInt { copy u }
            func gives() -> UInt { return 18446744073709551615 }
            """
        #expect(errors(source) == [])
    }

    @Test func `a literal that 'print' takes is an Int, as a generic function's literal argument defaults to one`() {
        let source = mainSource("print(18446744073709551615)")
        #expect(errors(source) == [.literalDoesntFit(type: "Int")])
    }

    @Test(arguments: ["f(1)", "f(1 + 2)", "f(-1)", "f(if c { 1 } else { 2 })"])
    func `an untyped number that overloads on Int and UInt both fit calls the one of its default type, Int`(
        call: String,
    ) {
        let source = mainSource("let c = true\nlet i: Int = \(call)\nprint(i)") + """

            func f(_ i: Int) -> Int { 0 }
            func f(_ u: UInt) -> UInt { 0 }
            """
        #expect(errors(source) == [])
    }

    @Test func `a typed argument calls the overload of its own type, whatever a number's default type is`() {
        let source = mainSource("let u: UInt = 1\nlet v: UInt = f(u)\nprint(v)") + """

            func f(_ i: Int) -> Int { 0 }
            func f(_ u: UInt) -> UInt { 0 }
            """
        #expect(errors(source) == [])
    }

    @Test func `a literal calls the one overload it fits, though that one doesn't take its default type`() {
        let source = mainSource("let u: UInt = h(5)\nprint(u)") + """

            func h(_ u: UInt) -> UInt { 0 }
            func h(_ b: Bool) -> Bool { true }
            """
        #expect(errors(source) == [])
    }

    @Test func `numbers that each overload gives only some of their default types make the call ambiguous`() {
        let source = mainSource("k(1, 2)") + "\nfunc k(_ i: Int, _ u: UInt) {}\nfunc k(_ u: UInt, _ i: Int) {}"
        #expect(errors(source) == [.ambiguousCall(name: "k")])
        #expect(ErrorCode.ambiguousCall(name: "k").message == "the call fits more than one 'k'")
    }

    @Test func `a number that fits overloads none of which takes its default type makes the call ambiguous`() {
        let source = mainSource("m(5)") + "\nfunc m(_ i: Int32) {}\nfunc m(_ u: UInt8) {}"
        #expect(errors(source) == [.ambiguousCall(name: "m")])
    }

    @Test(arguments: [
        "g(-1)",
        "g(-(1))",
        "g(-(1 + 2))",
        "g(-9223372036854775808)",
        "g(if c { -1 } else { 1 })",
        "g(if c { -(1 + 2) } else { 1 })",
        "pair([1, -1])",
    ])
    func `a call picks the overload whose parameter type holds a literal's value, or has a sign for its '-'`(
        call: String,
    ) {
        let source = mainSource("let c = true\nlet i: Int = \(call)\nprint(i)") + """

            func g(_ i: Int) -> Int { 0 }
            func g(_ u: UInt) -> UInt { 0 }
            func pair(_ a: [2 of Int]) -> Int { 0 }
            func pair(_ a: [2 of UInt]) -> UInt { 0 }
            """
        #expect(errors(source) == [])
    }

    @Test func `a call picks the UInt overload for a literal that only a UInt holds`() {
        let source = mainSource("let u: UInt = g(18446744073709551615)\nprint(u)") + """

            func g(_ i: Int) -> Int { 0 }
            func g(_ u: UInt) -> UInt { 0 }
            """
        #expect(errors(source) == [])
    }

    @Test(arguments: ["g(5)", "g(100 + 200)", "g(1 - 2)", "g(1 + -2)"])
    func `a literal both overloads hold, and arithmetic on literals, call the overload of their default type`(
        call: String,
    ) {
        let source = mainSource("let i: Int = \(call)\nprint(i)") + """

            func g(_ i: Int) -> Int { 0 }
            func g(_ u: UInt) -> UInt { 0 }
            """
        #expect(errors(source) == [])
    }

    @Test(arguments: ["h(-1)", "h(-(1 + 2))"])
    func `a call whose negative argument no overload takes is reported as fitting none`(call: String) {
        let source = mainSource(call) + "\nfunc h(_ u: UInt) {}\nfunc h(_ b: Bool) {}"
        #expect(diagnostics(source).map(\.description) == [
            "2:1: error[E0231]: no 'h' takes the arguments (Int)",
        ])
    }

    @Test func `a negative literal passed to a function with no overload is reported at the literal`() {
        let source = mainSource("k(-1)") + "\nfunc k(_ u: UInt) {}"
        #expect(diagnostics(source).map(\.description) == [
            "2:3: error[E0217]: the literal doesn't fit in a UInt",
        ])
    }

    @Test(arguments: [
        ("let u: UInt = if c { -1 } else { 2 }", "-1"),
        ("let v: UInt = 2\nlet u = if c { -1 } else { v }", "-1"),
        ("let v: UInt = 2\nprint(v + (if c { -1 } else { 2 }))", "-1"),
        ("let v: UInt = 2\nprint(if c { -1 } else { v })", "-1"),
        ("let a: [2 of UInt] = [1, -1]", "-1"),
    ])
    func `a negative literal inside a value that settles to UInt is reported at the literal`(
        body: String, literal: String,
    ) {
        let (codes, covered) = codesAndCoverage(inMain: "let c = true\n\(body)")
        #expect(codes == [.literalDoesntFit(type: "UInt")])
        #expect(covered == [literal])
    }

    @Test func `a literal with no position to type it is an Int`() {
        #expect(errors(mainSource("let x = 5\nlet u: UInt = x")) == [
            .integerDoesntWiden(found: "Int", expected: "UInt"),
        ])
    }

    @Test(arguments: [
        ("let u: UInt = -1", "-1"),
        ("let u: UInt = 2\nprint(u + -1)", "-1"),
        ("let u: UInt = 3 - -1", "-1"),
        ("let u: UInt = -(1)", "-(1)"),
    ])
    func `a negative literal doesn't fit in a UInt`(body: String, literal: String) {
        let (codes, covered) = codesAndCoverage(inMain: body)
        #expect(codes == [.literalDoesntFit(type: "UInt")])
        #expect(covered == [literal])
        #expect(ErrorCode.literalDoesntFit(type: "UInt").message == "the literal doesn't fit in a UInt")
    }

    @Test func `a literal above UInt.max doesn't fit in 64 bits`() {
        #expect(errors(mainSource("let u: UInt = 18446744073709551616")) == [.literalExceeds64Bits])
    }

    @Test(arguments: ["+", "-", "*", "/", "%", "<", "<=", ">", ">=", "==", "!="])
    func `an operator on an Int and a UInt is reported, since neither converts to the other`(op: String) {
        let (codes, covered) = codesAndCoverage(inMain: "let i = 1\nlet u: UInt = 1\nlet x = i \(op) u")
        #expect(codes == [.operandsDiffer(op: op, left: "Int", right: "UInt")])
        #expect(covered == ["i \(op) u"])
    }

    @Test func `an Int and a UInt that differ name both types`() {
        let message = ErrorCode.operandsDiffer(op: "+", left: "Int", right: "UInt").message
        #expect(message == "'+' needs operands of the same type, found Int and UInt")
    }

    @Test func `an operator on operands of the wrong kind names what it needs`() {
        #expect(ErrorCode.integerOperands(op: "+", left: "Bool", right: "Int").message ==
            "'+' needs integer operands, found Bool and Int")
        #expect(ErrorCode.signedOperand(op: "-", found: "UInt").message == "'-' needs a signed operand, found UInt")
    }

    @Test(arguments: [
        ("let u: UInt = 5\nlet v = -u", "-u"),
        ("let u: UInt = -(1 + 2)", "-(1 + 2)"),
        ("let u: UInt = -(-(1 + 2))", "-(-(1 + 2))"),
        ("let u: UInt = -(-1 + 2)", "-(-1 + 2)"),
    ])
    func `'-' on a UInt is reported, since negating any UInt but 0 overflows`(body: String, negation: String) {
        let (codes, covered) = codesAndCoverage(inMain: body)
        #expect(codes == [.signedOperand(op: "-", found: "UInt")])
        #expect(covered == [negation])
    }

    @Test(arguments: [
        "let i = -1\nprint(UInt(i))",
        "let u: UInt = 1\nlet i: Int = Int(u)\nprint(i)",
    ])
    func `'UInt(_:)' converts an Int, and 'Int(_:)' a UInt`(body: String) {
        #expect(errors(mainSource(body)) == [])
    }

    @Test(arguments: [
        "print(UInt(18446744073709551615))",
        "let u: UInt = UInt(5)\nprint(u)",
        "let i: Int = Int(-9223372036854775808)\nprint(i)",
    ])
    func `'UInt' or 'Int' called with one literal makes the literal a value of its type`(body: String) {
        #expect(errors(mainSource(body)) == [])
    }

    @Test(arguments: [
        ("let u = UInt(-1)", ErrorCode.literalDoesntFit(type: "UInt"), "-1"),
        ("let i = Int(18446744073709551615)", .literalDoesntFit(type: "Int"), "18446744073709551615"),
    ])
    func `a literal that 'UInt' or 'Int' is called with must fit in its type`(
        body: String, expected: ErrorCode, literal: String,
    ) {
        let (codes, covered) = codesAndCoverage(inMain: body)
        #expect(codes == [expected])
        #expect(covered == [literal])
    }

    @Test(arguments: [
        "let u: UInt = 1\nprint(UInt(u))",
        "let i = 1\nprint(Int(i))",
        "let i: Int = Int(1 + 2)\nprint(i)",
        "let u: UInt = UInt(1 + 2)\nprint(u)",
    ])
    func `a conversion takes a value of its own type, and an untyped one as its type's default`(body: String) {
        #expect(errors(mainSource(body)) == [])
    }

    @Test func `a conversion takes no Bool`() {
        let expected = ErrorCode.noMatchingFunction(name: "Int", arguments: "Bool")
        #expect(errors(mainSource("print(Int(true))")) == [expected])
    }

    @Test func `'Bool' has no initializer, so a call of it reports a missing member`() {
        let (codes, covered) = codesAndCoverage(inMain: "let b = Bool(true)")
        #expect(codes == [.noSuchMember(type: "Bool", name: "init")])
        #expect(covered == ["Bool"])
    }
}
