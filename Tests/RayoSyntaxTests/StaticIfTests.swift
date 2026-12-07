import RayoDiagnostics
import Testing
import RayoSyntax

/// Each of `items` as a summary: a declaration as its name, and a `static if` as its condition's text and its
/// branches' summaries, as `static if c {f} else {g}`.
private func summaries(of items: [FileItem], in source: String) -> [String] {
    items.map { item in
        switch item {
        case .declaration(let declaration):
            declaration.name ?? "unnamed"
        case .staticIf(let staticIf):
            "static if \(text(of: staticIf.condition, in: source)) {\(joined(staticIf.then, in: source))}"
                + (staticIf.otherwise.map { " else {\(joined($0, in: source))}" } ?? "")
        }
    }
}

/// The summaries of `items`, separated by `;`.
private func joined(_ items: [FileItem], in source: String) -> String {
    summaries(of: items, in: source).joined(separator: "; ")
}

/// The text that `expr` covers in `source`, or `failed` where it is nil.
private func text(of expr: Expr?, in source: String) -> String {
    guard let expr else { return "failed" }
    let bytes = Array(source.utf8)
    return String(decoding: bytes[expr.range.start.offset..<expr.range.end.offset], as: UTF8.self)
}

private func errors(_ source: String) -> [ErrorCode] {
    Parser.parse(source).diagnostics.map(\.code)
}

struct StaticIfTests {
    @Test(arguments: [
        ("static if a {\n    func f() {}\n}\nfunc g() {}", ["static if a {f}", "g"]),
        ("static if a {\n    func f() {}\n} else {\n    struct S\n    func f() {}\n}", ["static if a {f} else {S; f}"]),
        (
            "static if a { func f() {} } else static if b { func g() {} } else { func h() {} }",
            ["static if a {f} else {static if b {g} else {h}}"],
        ),
        ("static if a {\n    static if b {}\n}", ["static if a {static if b {}}"]),
        ("static if a {} else {}", ["static if a {} else {}"]),
    ])
    func `a file's 'static if' holds its condition and the items of each branch, and 'else static if' nests`(
        source: String, expected: [String],
    ) {
        let (file, diagnostics) = Parser.parse(source)
        #expect(diagnostics.isEmpty)
        #expect(summaries(of: file.items, in: source) == expected)
    }

    @Test func `a function body's 'static if' is a statement that holds its condition and each branch's block`() {
        let source = "func f() {\n    static if a { g() } else static if b { h()\n    i() } else {}\n}"
        let (file, diagnostics) = Parser.parse(source)
        #expect(diagnostics.isEmpty)
        guard case .declaration(.function(let function))? = file.items.first,
              case .staticIf(let outer) = function.body.statements.first?.kind,
              case .staticIf(let inner)? = outer.otherwise?.statements.first?.kind else {
            Issue.record("expected a function whose body is a 'static if' with an 'else static if'")
            return
        }
        #expect(text(of: outer.condition, in: source) == "a")
        #expect(outer.then.statements.count == 1)
        #expect(text(of: inner.condition, in: source) == "b")
        #expect(inner.then.statements.count == 2)
        #expect(inner.otherwise?.statements.count == 0)
    }

    @Test(arguments: [
        ("static func f() {}", [ErrorCode.missingStaticIf(found: .token("func"))]),
        ("func f() {\n    static let x = 1\n}", [.missingStaticIf(found: .token("let"))]),
        ("static if a {\n    let x = 1\n}", [.missingDeclaration(found: .token("let"))]),
        ("static if a {} else if b {}", [.missingBlock(found: .token("if"))]),
        ("static if a {\n    func f() {}", [.unclosedBlock(found: .endOfFile)]),
        ("struct S {\n    static if a {}\n}", [.missingDeclaration(found: .token("static"))]),
    ])
    func `malformed 'static if's`(source: String, expected: [ErrorCode]) {
        #expect(errors(source) == expected)
    }

    @Test func `a 'static if' whose condition fails to parse keeps its branches, and is reported`() {
        let source = "static if a == {\n    func f() {}\n} else {\n    func g() {}\n}"
        let (file, diagnostics) = Parser.parse(source)
        #expect(diagnostics.map(\.code) == [.missingExpression(found: .token("{"))])
        #expect(summaries(of: file.items, in: source) == ["static if failed {f} else {g}"])
    }

    @Test func `a syntax error in either branch is reported, and the parser goes on after it`() {
        let source = """
            static if a {
                func f() { copy }
            } else {
                func g() { copy }
            }
            func main() {
                static if a { copy } else { copy }
            }
            """
        #expect(errors(source) == Array(repeating: .missingCopiedName(found: .token("}")), count: 4))
    }
}
