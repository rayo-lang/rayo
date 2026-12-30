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
            "1:1: error[E0460]: an 'init' belongs in the body of a type or an extension, "
                + "since it makes a value of the type",
            "2:15: error[E0206]: 'lost' isn't declared",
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

struct `An enum's 'init'` {
    /// What checking an enum with the members `members`, beside `main` with the body `main`, reports.
    private func errorLines(inSide members: String, main: String = "") -> [String] {
        diagnostics("enum Side { case left, right\n\(members)\n}\nfunc main() { \(main) }").map(\.description)
    }

    @Test func `calls no 'self.init', since an enum has no primary initializer`() {
        #expect(errorLines(inSide: "init(n: Int) { self.init(n: n) }") == [
            "2:16: error[E0462]: 'self.init' is a statement of a struct's 'init', whose value it makes",
        ])
    }

    @Test(arguments: ["side", "copy local", "if n == 0 { .left } else { .right }", ".left"])
    func `may call another of the enum's initializers, or itself, and end with any value`(value: String) {
        let members = """
            init(_ n: Int, from side: Side) {
                let local = Side.left
                if n == 0 { self = \(value) } else { self = Side(again: n - 1) }
                _ = local
            }
            init(again n: Int) { self = Side(n, from: .right) }
            """
        #expect(errorLines(inSide: members) == [])
    }

    @Test func `reports a value of another type, and a second one with the same parameters`() {
        #expect(errorLines(inSide: "init(n: Int) { self = n }\ninit(n: Int) { self = .left }") == [
            "2:23: error[E0213]: expected Side, found Int",
            "3:1: error[E0202]: 'Side.init(n: Int)' is declared more than once",
        ])
    }

    @Test func `is called by the enum's name, and not by an implicit member`() {
        let initializer = "init(isLeft: Bool) { if isLeft { self = .left } else { self = .right } }"
        #expect(errorLines(inSide: initializer, main: "_ = Side(isLeft: true)") == [])
        #expect(errorLines(inSide: initializer, main: "let s: Side = .init(isLeft: true)\n_ = s") == [
            "4:29: error[E0458]: 'Side.init' isn't supported yet; call the initializer by the type's name, "
                + "as 'Side(…)'",
        ])
    }
}

struct `Initializers that never reach the primary one` {
    /// The error for the initializer `signature` of Fraction, at `position`.
    private static func error(_ signature: String, at position: String) -> String {
        "\(position): error[E0463]: 'Fraction.\(signature)' never reaches the primary initializer, "
            + "since no 'self.init' that it runs leads there"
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

    @Test func `are one error for each group where one group calls another, whichever comes first`() {
        let pair = """
            init(a n: Int) { if n == 0 { self.init(b: n) } else { self.init(c: n) } }
            init(b n: Int) { self.init(a: n) }
            """
        let alone = "init(c n: Int) { self.init(c: n) }"
        #expect(errorLines(inFraction: "\(pair)\n\(alone)") == [
            Self.error("init(a: Int)", at: "2:1"), Self.error("init(c: Int)", at: "4:1"),
        ])
        #expect(errorLines(inFraction: "\(alone)\n\(pair)") == [
            Self.error("init(c: Int)", at: "2:1"), Self.error("init(a: Int)", at: "3:1"),
        ])
    }

    @Test(arguments: [
        "init(n: Int) { if n == 0 { self.init(num: 1, den: 1) } else { self.init(n: n - 1) } }",
        "init(a n: Int) { self.init(b: n) }\ninit(b n: Int) { self.init(num: n, den: 1) }",
        // A way out through an initializer that isn't in the cycle.
        """
        init(a n: Int) { if n == 0 { self.init(b: n) } else { self.init(a: n - 1) } }
        init(b n: Int) { self.init(num: n, den: 1) }
        """,
        """
        init(a n: Int) { self.init(b: n) }
        init(b n: Int) { if n == 0 { self.init(c: n) } else { self.init(a: n - 1) } }
        init(c n: Int) { self.init(num: n, den: 1) }
        """,
    ])
    func `are no error where a path reaches it`(members: String) {
        #expect(errorLines(inFraction: members) == [])
    }

    @Test func `are no error where one of them has another error, since nothing says what it calls`() {
        #expect(errorLines(inFraction: "init(a n: Int) { self.init(b: n) }\ninit(b n: Int) { self.init(a: lost) }") == [
            "3:31: error[E0206]: 'lost' isn't declared",
        ])
    }

    @Test func `are reported at the first of them in the source, whichever the others call first`() {
        let members = """
            init(outside n: Int) { self.init(b: n) }
            init(a n: Int) { self.init(b: n) }
            init(b n: Int) { self.init(a: n) }
            """
        #expect(errorLines(inFraction: members) == [Self.error("init(a: Int)", at: "3:1")])
    }

    @Test func `are no error in an enum, which has no primary one`() {
        let members = "init(a n: Int) { self = E(b: n) }\ninit(b n: Int) { self = E(a: n) }"
        #expect(diagnostics("enum E { case one\n\(members)\n}\nfunc main() {}").map(\.description) == [])
    }
}

struct `A call that the primary initializer and another both fit` {
    /// Two enums with a case of one name, for the calls that pass `.x`.
    private static let enums = "enum A { case x }\nenum B { case x }"

    @Test(arguments: [
        // A literal that gives neither initializer its default type.
        ("struct S(let r: UInt8) { init(r: Float) { self.init(r: UInt8(r)) } }", "r: 1"),
        ("struct S(let r: UInt32)\nextension S { init(r: UInt8) { self.init(r: UInt32(r)) } }", "r: 1"),
        // An implicit member, which has no default type.
        ("struct S(let a: A) { init(a: B) { self.init(a: A.x)\n_ = a } }", "a: .x"),
    ])
    func `is an error, since a type's initializers are equally near`(type: String, arguments: String) {
        #expect(errors("func main() { _ = S(\(arguments)) }\n\(type)\n\(Self.enums)") == [.ambiguousCall(name: "S")])
    }

    @Test(arguments: ["r: small", "r: large", "r: 1", "r: 1.5", "r: 300"])
    func `takes the one whose types its arguments have, or that a literal fits or defaults to`(arguments: String) {
        let main = """
            func main() {
                let small: UInt8 = 1
                let large: Float = 1
                _ = small
                _ = large
                _ = S(\(arguments))
            }
            """
        let type = """
            struct S(let r: UInt8) {
                init(r: Float) { self.init(r: UInt8(r)) }
                init(r: Int) { self.init(r: UInt8(r)) }
            }
            """
        #expect(errors("\(main)\n\(type)") == [])
    }
}
