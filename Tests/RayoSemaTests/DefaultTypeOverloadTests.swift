import Testing
import RayoDiagnostics

/// Overloads whose result types tell them apart, so a call whose result a local of one of those types takes shows
/// which overload it reached.
private let overloads = """
    func f(_ i: Int) -> Int { 0 }
    func f(_ u: UInt) -> UInt { 0 }
    func p(_ a: Int, _ b: Int) -> Int { 0 }
    func p(_ a: UInt, _ b: UInt) -> UInt { 0 }
    func p(_ a: Int, _ b: UInt) -> Bool { true }
    func q(_ a: UInt, _ b: Int) -> Int { 0 }
    func q(_ a: UInt, _ b: UInt) -> UInt { 0 }
    func r(_ a: [2 of Int]) -> Int { 0 }
    func r(_ a: [2 of UInt]) -> UInt { 0 }
    func h(_ u: UInt) -> UInt { 0 }
    func h(_ b: Bool) -> Bool { true }
    func s(_ d: Double) -> Double { 0.0 }
    func s(_ i: Int8) -> Int8 { 0 }
    func t(_ u: UInt8) -> UInt8 { 0 }
    func t(_ f: Float) -> Float { 0.0 }
    """

struct DefaultTypeOverloadTests {
    @Test(arguments: [
        // A literal, which both overloads hold.
        ("f(1)", "Int"), ("f(5)", "Int"), ("f(0)", "Int"),
        // A negative literal, which only the signed overload holds.
        ("f(-1)", "Int"),
        // Arithmetic on literals, which fits every integer type, whatever its value.
        ("f(1 + 2)", "Int"), ("f(100 + 200)", "Int"), ("f(1 - 2)", "Int"), ("f(1 + -2)", "Int"),
        ("f(-(1 + 2))", "Int"),
        // An 'if' whose branches are untyped.
        ("f(if c { 1 } else { 2 })", "Int"),
        // Each untyped argument takes its default type, so the one overload of Ints for both wins.
        ("p(1, 2)", "Int"), ("p(1 + 2, 3)", "Int"),
        // A typed argument picks by its own type, and the untyped one beside it by its default type.
        ("q(u, 1)", "Int"), ("p(1, u)", "Bool"),
        // An array literal of numbers defaults to an array of Ints.
        ("r([1, 2])", "Int"),
        // A literal that only one overload holds, or a typed argument, picks that overload.
        ("f(18446744073709551615)", "UInt"), ("r([1, 18446744073709551615])", "UInt"),
        ("f(u)", "UInt"), ("p(u, u)", "UInt"),
        // A literal that only one overload takes picks it, though it isn't the literal's default type.
        ("h(5)", "UInt"),
    ])
    func `an untyped argument that several overloads fit calls the one that gives it its default type`(
        call: String, resultType: String,
    ) {
        let body = "let c = true\nlet u: UInt = 1\nlet result: \(resultType) = \(call)\n_ = c\n_ = u\n_ = result"
        #expect(errors(mainSource(body) + "\n" + overloads) == [])
    }

    @Test(arguments: [
        // A remainder, which only an integer type has, wherever it stands in the value.
        ("s(5 % 2)", "Int8"), ("s(-(5 % 2))", "Int8"), ("s(1 + 5 % 2)", "Int8"), ("s(5 % 2 * 3)", "Int8"),
        // A negation of arithmetic, which only a signed type has, wherever it stands in the value.
        ("t(-(1 + 2))", "Float"), ("t(1 + -(1 + 2))", "Float"),
    ])
    func `an untyped argument calls the one overload whose type has every operator in it`(
        call: String,
        resultType: String,
    ) {
        let body = "let result: \(resultType) = \(call)\n_ = result"
        #expect(errors(mainSource(body) + "\n" + overloads) == [])
    }

    @Test(arguments: [
        // Each overload gives only one of the numbers its default type.
        ("k(1, 2)", "func k(_ i: Int, _ u: UInt) {}\nfunc k(_ u: UInt, _ i: Int) {}"),
        // No overload takes an Int.
        ("m(5)", "func m(_ i: Int32) {}\nfunc m(_ u: UInt8) {}"),
        ("m(1 + 2)", "func m(_ i: Int32) {}\nfunc m(_ u: UInt8) {}"),
        // An implicit member has no default type, so no overload gives it one.
        ("n(.init(repeating: 1))", "func n(_ a: [2 of Int]) {}\nfunc n(_ a: [3 of Int]) {}"),
    ])
    func `a call stays ambiguous where no single overload gives every untyped argument its default type`(
        call: String, declarations: String,
    ) {
        let name = String(call.prefix(1))
        #expect(errors(mainSource(call) + "\n" + declarations) == [.ambiguousCall(name: name)])
        #expect(ErrorCode.ambiguousCall(name: name).message == "the call fits more than one '\(name)'")
    }

    @Test func `a call reaches no overload where none has every operator of an untyped argument`() {
        #expect(errors(mainSource("t(-(5 % 2))") + "\n" + overloads) == [
            .noMatchingFunction(name: "t", arguments: "Int"),
        ])

        // A remainder that holds a float literal has no type at all, so the error is the operator's own.
        #expect(errors(mainSource("s(5.5 % 2)") + "\n" + overloads) == [
            .integerOperands(op: "%", left: "Double", right: "Double"),
        ])
    }

    // The overload whose parameter's type failed might have been the one of the default type, so the call reaches
    // neither, and only the failed type is reported.
    @Test func `an untyped argument picks no overload beside one whose parameter type failed`() {
        let source = mainSource("f(1)") + "\nfunc f(_ x: Nope) {}\nfunc f(_ x: Int) {}"
        #expect(errors(source) == [.notAType(name: "Nope")])
    }
}
