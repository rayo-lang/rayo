import Testing
import RayoDiagnostics

/// A struct of 2^31 bytes, one more than a value on the stack may take.
private let big = "struct Big(var a: [268435456 of Int])"

/// An enum too large for the stack, since a case of it holds a `Big`.
private let bigEnum = "enum Held { case some(Big), none }\n\(big)"

struct StackSizeTests {
    @Test(arguments: [
        (
            "var a: [1000000000000000000 of Int] = .init(repeating: 1)\nprint(a[0])",
            "[1000000000000000000 of Int]" as TypeName, "[1000000000000000000 of Int]",
        ),
        ("var a: [2147483648 of Bool]", "[2147483648 of Bool]", "[2147483648 of Bool]"),
        ("let b = Big(a: .init(repeating: 1))", "Big", "Big(a: .init(repeating: 1))"),
        ("print(Big(a: .init(repeating: 1)).a[0])", "Big", "Big(a: .init(repeating: 1))"),
        ("_ = Big(a: .init(repeating: 1))", "Big", "Big(a: .init(repeating: 1))"),
        ("Big(a: .init(repeating: 1)).a[0] = 2", "Big", "Big(a: .init(repeating: 1))"),
    ])
    func `a local or a temporary too large for the stack is reported once, where its type comes from`(
        body: String, type: TypeName, covered: String,
    ) {
        let source = "\(mainSource(body))\n\(big)"
        let reported = diagnostics(source)
        #expect(reported.map(\.code) == [.tooLargeForStack(type: type)])
        #expect(coveredText(reported, in: source) == [covered])
    }

    @Test(arguments: [
        ("func f(_ a: &[2147483648 of Bool]) {}", "[2147483648 of Bool]" as TypeName, "[2147483648 of Bool]"),
        (
            "func f() -> [2147483648 of Bool] { .init(repeating: false) }",
            "[2147483648 of Bool]", "[2147483648 of Bool]",
        ),
        ("func f() { Big(a: .init(repeating: 1)) }", "Big", "Big(a: .init(repeating: 1))"),
    ])
    func `a parameter or a result too large for the stack is reported once, where its type comes from`(
        declaration: String, type: TypeName, covered: String,
    ) {
        let source = "func main() {}\n\(declaration)\n\(big)"
        let reported = diagnostics(source)
        #expect(reported.map(\.code) == [.tooLargeForStack(type: type)])
        #expect(coveredText(reported, in: source) == [covered])
    }

    @Test(arguments: [
        "func f(_ a: &[2147483647 of Bool]) -> [2147483647 of Bool] { copy a }",
        "func f() {\n    var a: [2147483647 of Bool] = .init(repeating: false)\n    a[0] = true\n}",
        big,
    ])
    func `a value of up to 2147483647 bytes fits on the stack, and a type may be larger while no value of it is there`(
        source: String,
    ) {
        #expect(errors("func main() {}\n" + source) == [])
    }

    // A `when` that takes its subject's value holds it on the stack, in a local or in the names its arms bind.
    @Test(arguments: [
        ("copy p.pointee", "{ .some(b) { print(b.a[0]) } .none {} }"),
        ("consume p.pointee", "{ .some(b) { print(b.a[0]) } .none {} }"),
        ("consume p.pointee", "{ .some(_) {} .none {} }"),
        ("consume p.pointee", "{ else {} }"),
        ("Held.some(Big(a: .init(repeating: 1)))", "{ .some(b) { print(b.a[0]) } .none {} }"),
        ("if c { copy p.pointee } else { .none }", "{ .some(b) { print(b.a[0]) } .none {} }"),
    ])
    func `a 'when' subject too large for the stack is reported once, at the subject`(subject: String, arms: String) {
        let source = "func main() {}\nfunc f(_ p: *Held, _ c: Bool) { unsafe { when \(subject) \(arms) } }\n\(bigEnum)"
        let reported = diagnostics(source)
        #expect(reported.map(\.code) == [.tooLargeForStack(type: "Held")])
        #expect(coveredText(reported, in: source) == [subject])
    }

    // A subject that doesn't say how it is taken is reported for that, and for its size, as a `let`'s value is.
    @Test func `a bare 'when' subject too large for the stack is reported for both`() {
        let arms = "{ .some(b) { print(b.a[0]) } .none {} }"
        let source = "func main() {}\nfunc f(_ p: *Held) { unsafe { when p.pointee \(arms) } }\n\(bigEnum)"
        let reported = diagnostics(source)
        #expect(reported.map(\.code.number) == [322, 276])
        #expect(coveredText(reported, in: source) == ["p.pointee", "p.pointee"])
    }

    @Test(arguments: ["&p.pointee", "mutable p.pointee"])
    func `a 'when' may borrow a subject too large for the stack, since the value stays in its place`(subject: String) {
        let arms = "{ .some(b) where b.a[0] > 0 { print(b.a[1]) } .some(b) { print(b.a[0]) } .none {} }"
        #expect(errors("func main() {}\nfunc f(_ p: *Held) { unsafe { when \(subject) \(arms) } }\n\(bigEnum)") == [])
    }
}
