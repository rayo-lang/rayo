import Testing
import RayoDiagnostics

struct WideningTests {
    @Test(arguments: [
        ("Int8", "Int16"), ("Int16", "Int32"), ("Int32", "Int64"), ("Int8", "Int64"),
        ("UInt8", "UInt16"), ("UInt16", "UInt32"), ("UInt32", "UInt64"), ("UInt8", "UInt64"),
        ("UInt8", "Int16"), ("UInt16", "Int32"), ("UInt32", "Int64"),
    ])
    func `an integer widens to a wider type of its sign, and an unsigned one to a wider signed type`(
        narrow: String, wide: String,
    ) {
        #expect(errors(mainSource("let a: \(narrow) = 1\nlet b: \(wide) = a\nprint(Int(b))")) == [])
    }

    @Test(arguments: [
        ("Int16", "Int8"), ("Int32", "Int16"), ("Int8", "UInt8"), ("Int8", "UInt64"), ("UInt8", "Int8"),
        ("Int", "Int64"), ("Int64", "Int"), ("UInt", "UInt64"), ("UInt64", "UInt"), ("Int", "UInt"), ("UInt", "Int"),
        ("Int64", "Int32"), ("UInt32", "Int32"),
    ])
    func `an integer that doesn't widen to the expected type names the conversion to write`(
        found: String, expected: String,
    ) {
        let (codes, covered) = codesAndCoverage(inMain: "let a: \(found) = 1\nlet b: \(expected) = a")
        #expect(codes == [.integerDoesntWiden(found: .named(found), expected: .named(expected))])
        #expect(covered == ["a"])
    }

    // Their width changes with the target.
    @Test(arguments: [
        ("Int8", "Int"), ("Int16", "Int"), ("Int32", "Int"), ("UInt8", "Int"), ("UInt32", "Int"),
        ("UInt8", "UInt"), ("UInt16", "UInt"), ("UInt32", "UInt"),
        ("Int", "Int64"), ("UInt", "UInt64"), ("UInt", "Int64"),
    ])
    func `no integer widens to Int or UInt, and they widen to none`(
        found: String, expected: String,
    ) {
        let (codes, covered) = codesAndCoverage(inMain: "let a: \(found) = 1\nlet b: \(expected) = a")
        #expect(codes == [.integerDoesntWiden(found: .named(found), expected: .named(expected))])
        #expect(covered == ["a"])
    }

    @Test func `the error for an integer that doesn't widen names the conversion to write`() {
        #expect(ErrorCode.integerDoesntWiden(found: "Int32", expected: "Int16").message ==
            "an Int32 doesn't widen to an Int16; write 'Int16(…)' to convert it")
    }

    @Test(arguments: [
        ("let a: Int32 = 1\ntakes(a)", "func takes(_ x: Int16) {}", "a"),
        ("let a: Int32 = 1\nprint(Int(gives(a)))", "func gives(_ x: Int32) -> Int16 { return x }", "x"),
        ("let a: Int32 = 1\nvar b: Int16 = 0\nb = a\nprint(Int(b))", "", "a"),
    ])
    func `a narrowing argument, return or assignment names the conversion to write`(
        body: String, declaration: String, narrowed: String,
    ) {
        let source = mainSource(body) + "\n" + declaration
        let reported = diagnostics(source)
        #expect(reported.map(\.code) == [.integerDoesntWiden(found: "Int32", expected: "Int16")])
        #expect(coveredText(reported, in: source) == [narrowed])
    }

    @Test func `a narrowing field value is the initializer's own mismatch, which names the field`() {
        let source = mainSource("let a: Int32 = 1\nlet s = Save(hp: a)\nprint(Int(s.hp))")
            + "\nstruct Save(var hp: Int16)"
        #expect(errors(source) == [.fieldTypeMismatch(field: "hp", expected: "Int16", found: "Int32")])
    }

    @Test func `two integers of two widths give a value of the wider type`() {
        let (codes, covered) = codesAndCoverage(inMain: "let a: Int16 = 1\nlet b: Int32 = 2\nlet c: Int16 = a + b")
        #expect(codes == [.integerDoesntWiden(found: "Int32", expected: "Int16")])
        #expect(covered == ["a + b"])
    }

    @Test(arguments: ["x32 += i16", "x32 -= u8", "x32 *= i16", "let less = u8 < x32", "let same = i16 == x32"])
    func `an operator widens its narrower operand to the other's type`(statement: String) {
        let body = "let i16: Int16 = 1\nlet u8: UInt8 = 2\nvar x32: Int32 = 3\n\(statement)\nprint(Int(x32))"
        #expect(errors(mainSource(body)) == [])
    }

    @Test func `a compound assignment whose operator gives a wider value than its target names the conversion`() {
        let (codes, covered) = codesAndCoverage(inMain: "var i16: Int16 = 1\nlet x32: Int32 = 2\ni16 += x32")
        #expect(codes == [.integerDoesntWiden(found: "Int32", expected: "Int16")])
        #expect(covered == ["x32"])
    }

    @Test(arguments: [
        ("Int8", "UInt8"), ("Int", "Int64"), ("UInt64", "UInt"), ("Int", "UInt"), ("Int16", "Int"), ("UInt", "UInt8"),
    ])
    func `an operator on two types neither of which widens to the other is reported`(left: String, right: String) {
        let (codes, covered) = codesAndCoverage(inMain: "let a: \(left) = 1\nlet b: \(right) = 1\nlet c = a + b")
        #expect(codes == [.operandsDiffer(op: "+", left: .named(left), right: .named(right))])
        #expect(covered == ["a + b"])
    }

    @Test(arguments: ["Int8", "Int16", "Int32", "UInt8", "UInt16", "UInt32"])
    func `'print' takes no fixed-width integer`(type: String) {
        let (codes, covered) = codesAndCoverage(inMain: "let i: \(type) = 1\nprint(i)")
        #expect(codes == [.noMatchingFunction(name: "print", arguments: type)])
        #expect(covered == ["print(i)"])
    }

    @Test(arguments: ["Int8", "Int16", "Int32", "UInt8", "UInt16", "UInt32"])
    func `'print' takes a fixed-width integer that the program converts to an Int or a UInt`(type: String) {
        #expect(errors(mainSource("let i: \(type) = 1\nprint(Int(i))\nprint(UInt(i))")) == [])
    }

    @Test func `a call picks the one overload that takes an argument with no widening`() {
        let source = mainSource("let a: Int16 = 1\nlet b: Int32 = f(a)\nprint(Int(b))") + """

            func f(_ x: Int16) -> Int32 { 0 }
            func f(_ x: Int32) -> Int32 { 0 }
            func f(_ x: Int) -> Int32 { 0 }
            """
        #expect(errors(source) == [])
    }

    @Test func `a call that only widened arguments fit, in more than one overload, is ambiguous`() {
        let source = mainSource("let a: Int8 = 1\nf(a)") + "\nfunc f(_ x: Int16) {}\nfunc f(_ x: Int32) {}"
        #expect(errors(source) == [.ambiguousCall(name: "f")])
    }

    // Lending a bare place to a borrowing parameter is a conversion too, so neither overload takes `a` as it is.
    @Test func `a call that a lend fits in one overload and a widening in another is ambiguous`() {
        let declarations = "\nfunc f(_ x: &Int16) {}\nfunc f(_ x: Int32) {}"
        #expect(errors(mainSource("let a: Int16 = 1\nf(a)") + declarations) == [.ambiguousCall(name: "f")])
        #expect(errors(mainSource("let a: Int16 = 1\nf(&a)") + declarations) == [])
    }

    // Every overload owns the reference's value, so taking it tells none apart, and the one of its own type wins.
    @Test(arguments: ["print(Int(Int32(x)))", "g(x)", "ref let r = &x\ng(r)"])
    func `a call that every overload takes a reference's value in picks the one of the value's own type`(
        body: String,
    ) {
        let declarations = "func g(_ x: Int16) { _ = x }\nfunc g(_ x: Int64) { _ = x }"
        #expect(errors("func main() {}\nfunc f(_ x: &Int16) {\n\(body)\n}\n\(declarations)") == [])
    }

    @Test(arguments: ["let a: Int16 = 1\nlet b = Int32(a)", "let a: UInt8 = 1\nlet b = UInt(a)"])
    func `a conversion that the argument widens to is called as the one from the argument's own type`(body: String) {
        #expect(errors(mainSource(body + "\nprint(Int(b))")) == [])
    }

    @Test func `a 'ref var' refers to a place of its own type, which doesn't widen`() {
        let reported = diagnostics(mainSource("let a: Int16 = 1\nref var r: Int32 = a"))
        #expect(reported.map(\.code) == [.typeMismatch(expected: "Int32", found: "Int16")])
    }

    @Test func `a place lent for change keeps its own type, which doesn't widen`() {
        let source = mainSource("var a: Int16 = 1\ngrow(mutable a)") + "\nfunc grow(_ x: mutable &Int32) {}"
        let reported = diagnostics(source)
        #expect(reported.map(\.code) == [.typeMismatch(expected: "Int32", found: "Int16")])
    }
}
