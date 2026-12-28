import Testing
import RayoDiagnostics

struct UnsafeBlockTests {
    @Test(arguments: [
        "unsafe {\nlet a = 1\nprint(a)\n}\nprint(a)",
        "let v = unsafe {\nlet a = 1\na\n}\nprint(v)\nprint(a)",
    ])
    func `a local that an 'unsafe' block declares ends with the block`(body: String) {
        let (codes, covered) = codesAndCoverage(inMain: body)
        #expect(codes == [.notDeclared(name: "a")])
        #expect(covered == ["a"])
    }

    @Test(arguments: [
        "let v: Int16 = unsafe {\nlet a: Int8 = 1\na + 1\n}\nprint(Int(v))",
        "let c = true\nlet y = if c { unsafe { 1 } } else { 2 }\nprint(y)",
        "let v = unsafe { unsafe { 1 } }\nprint(v)",
        "print(unsafe { 1 })",
        "let a = 1\nref let r = unsafe { &a }\nprint(r)",
    ])
    func `an 'unsafe' block used for its value gives the value it ends in, which settles as the block does`(
        body: String,
    ) {
        #expect(errors(mainSource(body)) == [])
    }

    @Test func `the value an 'unsafe' block ends in is reported where it doesn't fit the block's position`() {
        let (codes, covered) = codesAndCoverage(inMain: "let b: Bool = unsafe {\nlet a = 1\na + 1\n}\nprint(b)")
        #expect(codes == [.typeMismatch(expected: "Bool", found: "Int")])
        #expect(covered == ["a + 1"])
    }

    @Test(arguments: [
        ("let v = unsafe {}\nprint(v)", "unsafe {}"),
        ("var x = 1\nprint(x)\nlet v = unsafe { x = 2 }", "unsafe { x = 2 }"),
    ])
    func `an 'unsafe' block used for its value needs an expression at its end`(body: String, block: String) {
        let (codes, covered) = codesAndCoverage(inMain: body)
        #expect(codes == [.valuelessUnsafeBlock])
        #expect(covered == [block])
    }

    @Test func `an 'unsafe' block that ends in a statement that failed to parse reports only the syntax error`() {
        #expect(errors(mainSource("let v = unsafe { copy }\nprint(v)")) == [.missingCopiedName(found: .token("}"))])
    }

    @Test func `the value an 'unsafe' block statement ends in goes unused, and is reported`() {
        #expect(errorLines(inMain: "unsafe { 1 }") == [
            "2:10: error[E0235]: the Int value isn't used; write '_ =' before it to drop it",
        ])
    }

    @Test func `a 'ref let' of a local that an 'unsafe' block declares says the local ends with the block`() {
        #expect(errorLines(inMain: "ref let x = unsafe {\nlet t = 1\n&t\n}\nprint(x)") == [
            "4:2: error[E0279]: 't' ends with its block before 'x' does; declare 'let' and write 'consume t' "
                + "or 'copy t'",
        ])
    }

    @Test func `code after an 'unsafe' block that returns can't run, so it needs no 'return'`() {
        #expect(errors("func main() {}\nfunc f() -> Int {\nunsafe {\nreturn 1\n}\n}") == [])
    }

    // A block that runs statements gives a temporary. As with an `if`, its value is only read, and a `mutable` in a
    // position that only reads is unsupported.
    @Test func `a parameter that borrows its argument for change takes no 'unsafe' block that runs statements`() {
        let body = "var a = 1\ngrow(unsafe {\nprint(a)\nmutable a\n})\nprint(a)"
        let source = mainSource(body) + "\nfunc grow(_ x: mutable &Int) {}"
        #expect(diagnostics(source).map(\.description) == [
            "5:1: error[E0289]: \(ErrorCode.unsupportedMutableReference.message)",
        ])
    }

    @Test(arguments: ["grow(unsafe mutable a)", "grow(unsafe { mutable a })", "show(unsafe &a)", "show(unsafe a)"])
    func `'unsafe' with nothing to run before its value gives its position to the value`(call: String) {
        let declarations = "\nfunc grow(_ x: mutable &Int) {}\nfunc show(_ x: &Int) {}"
        #expect(errors(mainSource("var a = 1\n\(call)\nprint(a)") + declarations) == [])
    }

    @Test(arguments: [
        ("var x = 1\nprint(x)\nunsafe x = 5", "unsafe x"),
        ("var a = 1\ngrow(mutable unsafe a)\nprint(a)", "unsafe a"),
    ])
    func `a change can't go through 'unsafe', which only reads the place it names`(body: String, reader: String) {
        let source = mainSource(body) + "\nfunc grow(_ x: mutable &Int) {}"
        #expect(errors(source) == [.changeOfReadPlace(reader: reader, remedy: .withoutUnsafe)])
    }
}
