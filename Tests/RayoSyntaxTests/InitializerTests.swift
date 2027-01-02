import RayoDiagnostics
import RayoSyntax
import RayoSyntaxTestSupport
import Testing

/// The members in the body of the first declaration of `source`, and what parsing `source` reports.
private func members(of source: String) -> (members: [Declaration], errors: [String]) {
    let (file, diagnostics) = parseSource(source)
    return (file.declarations.first?.members ?? [], diagnostics.map(\.description))
}

/// The initializer that `member` declares, or nil where it declares none.
private func initializer(_ member: Declaration) -> InitDecl? {
    guard case .initializer(let initializer) = member.kind else {
        return nil
    }
    return initializer
}

struct `An 'init'` {
    @Test(arguments: ["struct Fraction(let num: Int, let den: Int)", "enum Fraction"])
    func `is a member of a struct's or an enum's body, beside its functions`(header: String) {
        // Read a body with an initializer before and after a function.
        let (members, errors) = members(of: """
            \(header) {
                init(whole n: Int) { self.init(num: n, den: 1) }
                func f() {}
                init() {}
            }
            """)

        // Each initializer keeps its parameters and its statements.
        #expect(errors.isEmpty)
        let initializers = members.map(initializer)
        #expect(initializers.map { $0?.parameters.map(\.name) } == [["n"], nil, []])
        #expect(initializers.map { $0?.parameters.map(\.label) } == [["whole"], nil, []])
        #expect(initializers.map { $0?.body.statements.count } == [1, nil, 0])
        #expect(members.map(\.name) == [nil, "f", nil])
    }

    @Test func `covers its keyword, its parameters and its block, and declares no type`() throws {
        let source = "struct S(let n: Int) {\n    init(a: Int) { print(a) }\n}"
        let member = try #require(members(of: source).members.first)
        let bytes = Array(source.utf8)[member.location.start.offset..<member.location.end.offset]
        #expect(String(decoding: bytes, as: UTF8.self) == "init(a: Int) { print(a) }")
        #expect(!member.declaresType)
    }

    @Test func `may break its parameters over lines, one of them labeled by a keyword`() {
        let (members, errors) = members(of: """
            struct S(let n: Int) {
                init(
                    in a: Int,
                    b: Int,
                ) {
                    self.init(n: a + b)
                }
            }
            """)
        #expect(errors.isEmpty)
        #expect(members.map { initializer($0)?.parameters.map(\.label) } == [["in", "b"]])
    }

    @Test(arguments: [
        ("mutating init() { print(1) }", "2:5: error[E0159]: an 'init' takes no modifier; remove 'mutating'"),
        ("static init() { print(1) }", "2:5: error[E0159]: an 'init' takes no modifier; remove 'static'"),
        ("extern(c) init() { print(1) }", "2:5: error[E0159]: an 'init' takes no modifier; remove 'extern'"),
        ("init() -> Self { print(1) }",
         "2:12: error[E0160]: an 'init' takes no result type; remove the '->' and its type"),
        ("init() -> Int!Bad { print(1) }",
         "2:12: error[E0160]: an 'init' takes no result type; remove the '->' and its type"),
        ("init() -> Self!Bad { print(1) }", "2:12: error[E0163]: an 'init' that can fail isn't supported yet"),
        ("init() -> Self! { print(1) }", "2:12: error[E0163]: an 'init' that can fail isn't supported yet"),
        ("init() -> 5 { print(1) }", "2:15: error[E0109]: expected a type, found '5'"),
    ])
    func `with a part that only a function has gives one error, and keeps its body`(member: String, error: String) {
        let (members, errors) = members(of: "struct S {\n    \(member)\n    func f() {}\n}")
        #expect(errors == [error])
        #expect(members.map { initializer($0)?.body.statements.count } == [1, nil])
    }

    @Test(arguments: [
        ("init { print(1) }", "2:10: error[E0158]: expected '(' after 'init', found '{'"),
        ("init?(n: Int) { print(1) }", "2:9: error[E0101]: unexpected character '?'"),
        ("init<T>(n: Int) { print(1) }", "2:9: error[E0158]: expected '(' after 'init', found '<'"),
        ("init(n) { print(1) }", "2:11: error[E0121]: expected ':' and the parameter's type, found ')'"),
        ("init(n: Int)", "2:17: error[E0110]: expected '{' to begin a block, found a newline"),
        ("init() -> 5", "2:15: error[E0109]: expected a type, found '5'"),
        ("init() ->", "2:14: error[E0109]: expected a type, found a newline"),
    ])
    func `that fails gives one error, and the member after it still parses`(member: String, error: String) {
        // Read the initializer that fails, and the function after it.
        let (members, errors) = members(of: "struct S {\n    \(member)\n    func f() {}\n}")

        // The tree keeps that an initializer failed there.
        #expect(errors == [error])
        #expect(members.map(\.name) == [nil, "f"])
        guard case .failed(let failed)? = members.first?.kind else {
            Issue.record("the initializer parsed")
            return
        }
        #expect(failed.kind == .initializer)
    }

    @Test(arguments: [
        ("struct S {\n    init(a: Int,\n         in b: Int {}\n    func c() {}\n}", ["3:20 E0119"]),
        ("enum E {\n    case a(Int\n    init(b: Int) {}\n    )\n}", ["2:15 E0148", "4:5 E0104"]),
    ])
    func `begins a declaration at the start of a line, where a bracket before it is never closed`(
        source: String,
        expected: [String],
    ) {
        let reported = parseSource(source).diagnostics.map { diagnostic in
            let start = diagnostic.range.map { "\($0.start.line):\($0.start.column)" } ?? "nowhere"
            return "\(start) \(diagnostic.code.identifier)"
        }
        #expect(reported == expected)
    }

    @Test func `begins the next member after one that no keyword begins`() {
        let (members, errors) = members(of: "struct S {\n    let id = 1\n    init() {}\n}")
        #expect(errors.count == 1)
        #expect(members.compactMap(initializer).count == 1)
    }

    @Test func `is still a member's name after a '.'`() {
        let (file, errors) = parseSource("func f() {\n    self.init(a: 1)\n    _ = S.init(a: 1)\n    _ = .init(1)\n}")
        #expect(errors.isEmpty)
        #expect(file.declarations.count == 1)
    }
}
