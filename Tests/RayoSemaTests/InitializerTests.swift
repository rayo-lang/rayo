import RayoDiagnostics
import Testing

/// What checking the struct `Fraction`, whose body holds `members`, beside `main` with the body `main` reports.
private func errorLines(inFraction members: String, main: String = "") -> [String] {
    let header = "struct Fraction(let num: Int, var den: Int) {"
    return diagnostics("\(header)\n\(members)\n}\nfunc main() { \(main) }").map(\.description)
}

struct `The declaration of an 'init'` {
    @Test func `is an error outside a type's body, and the code after it is still checked`() {
        #expect(diagnostics("init() { print(1) }\nfunc main() { lost() }").map(\.description) == [
            "1:1: error[E0460]: an 'init' belongs in a type's body, since it makes a value of the type",
            "2:15: error[E0206]: 'lost' isn't declared",
        ])
    }

    @Test func `in an enum's body is reported as unsupported`() {
        #expect(diagnostics("enum S { case a\n    init(a: Int) {}\n}\nfunc main() {}").map(\.description) == [
            "2:5: error[E0275]: declarations in a type's body aren't supported",
        ])
    }

    @Test func `that takes the arguments of another is an error, whose uses report nothing more`() {
        let initializer = "init(whole n: Int) { self.init(num: n, den: 1) }"
        #expect(errorLines(inFraction: "\(initializer)\n\(initializer)", main: "_ = Fraction(whole: 1)") == [
            "3:1: error[E0202]: 'Fraction.init(whole: Int)' is declared more than once",
        ])
    }

    @Test func `that takes the arguments of the primary initializer is an error that names both`() {
        #expect(errorLines(inFraction: "init(num: Int, den: Int) { self.init(num: num, den: den) }") == [
            "2:1: error[E0461]: 'Fraction.init(num: Int, den: Int)' takes the same arguments as the primary "
                + "initializer 'Fraction(num: Int, den: Int)'",
        ])
    }

    @Test func `that failed to parse leaves the calls of the type's name with no error of their own`() {
        #expect(errorLines(inFraction: "init(whole) {}", main: "_ = Fraction(whole: 1)") == [
            "2:11: error[E0121]: expected ':' and the parameter's type, found ')'",
        ])
    }
}

struct `The body of an 'init'` {
    @Test(arguments: [
        ("return 1", "2:17: error[E0213]: expected Void, found Int"),
        ("return self", "2:17: error[E0213]: expected Void, found Fraction"),
    ])
    func `returns no value of its own`(statement: String, error: String) {
        #expect(errorLines(inFraction: "init() { \(statement) }") == [error])
    }

    @Test func `can't assign a 'let' field once 'self' exists, and can assign a 'var' field`() {
        let body = "self.init(num: 1, den: 2)\nself.den = 3\nself.num = 4"
        #expect(errorLines(inFraction: "init() {\n\(body)\n}") == [
            "5:6: error[E0252]: 'num' is a 'let' field, so it can't change",
        ])
    }

    @Test func `reports a call of 'self.init' that no initializer takes`() {
        #expect(errorLines(inFraction: "init() { self.init(half: 1) }") == [
            "2:10: error[E0231]: no 'self.init' takes the arguments (half: Int)",
        ])
    }
}

struct `A call of 'self.init'` {
    private static let error = "error[E0462]: 'self.init' is a statement of a struct's 'init', whose value it makes"

    @Test(arguments: [
        "func f() { self.init(num: 1, den: 2) }",
        "mutating func f() { self.init(num: 1, den: 2) }",
        "init() { let a = self.init(num: 1, den: 2) }",
        "init() { print(self.init(num: 1, den: 2).num) }",
    ])
    func `is an error anywhere but as a statement of an 'init'`(member: String) {
        let reported = errorLines(inFraction: member)
        #expect(reported.count == 1)
        #expect(reported.first?.hasSuffix(Self.error) == true, "\(reported)")
    }
}

struct `Initializers that never reach the primary one` {
    /// The error for the initializer `signature` of Fraction, at `position`.
    private static func error(_ signature: String, at position: String) -> String {
        "\(position): error[E0463]: 'Fraction.\(signature)' never reaches the primary initializer, "
            + "since each 'self.init' that it runs leads back to it"
    }

    @Test func `are one error for each group that calls itself, and none for an initializer that calls the group`() {
        let members = """
            init(outside n: Int) { self.init(a: n) }
            init(a n: Int) { self.init(b: n) }
            init(b n: Int) { if n == 0 { self.init(a: n) } else { self.init(b: n - 1) } }
            init(alone n: Int) { self.init(alone: n) }
            """
        #expect(errorLines(inFraction: members) == [
            Self.error("init(a: Int)", at: "3:1"), Self.error("init(alone: Int)", at: "5:1"),
        ])
    }

    @Test(arguments: [
        "init(n: Int) { if n == 0 { self.init(num: 1, den: 1) } else { self.init(n: n - 1) } }",
        "init(a n: Int) { self.init(b: n) }\ninit(b n: Int) { self.init(num: n, den: 1) }",
        "init(a n: Int) { self.init(b: n) }\ninit(b n: Int) { self.init(a: lost) }",
    ])
    func `are no error where a path reaches it, or where one of them has another error`(members: String) {
        #expect(errorLines(inFraction: members).allSatisfy { !$0.contains("E0463") })
    }
}
