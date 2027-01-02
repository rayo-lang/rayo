import RayoDiagnostics
import Testing
import RayoSyntax
import RayoSyntaxTestSupport

/// Each of `items` as a summary: a declaration as its name, and a `static if` as its condition's text and its
/// branches' summaries, as `static if c {f} else static if d {g} else {h}`, or `failed static if {f; g}` for one that
/// failed.
private func summaries(of items: [FileItem], in source: String) -> [String] {
    items.map { item in
        switch item {
        case .declaration(let declaration): declaration.name ?? "unnamed"
        case .staticIf(let staticIf): summary(of: staticIf, in: source)
        case .failedStaticIf(let items):
            "failed static if {\(joined(items, in: source))}"
        }
    }
}

/// `staticIf` as a summary, as `static if c {f} else {g}`.
private func summary(of staticIf: StaticIf<[FileItem]>, in source: String) -> String {
    let kept = "static if \(text(of: staticIf.condition, in: source)) {\(joined(staticIf.then, in: source))}"
    return switch staticIf.otherwise {
    case nil: kept
    case .branch(let items): "\(kept) else {\(joined(items, in: source))}"
    case .staticIf(let next): "\(kept) else \(summary(of: next, in: source))"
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
    return String(decoding: bytes[expr.location.start.offset..<expr.location.end.offset], as: UTF8.self)
}

private func errors(_ source: String) -> [ErrorCode] {
    syntaxErrors(in: source).map(\.code)
}

struct StaticIfTests {
    @Test(arguments: [
        ("static if a {\n    func f() {}\n}\nfunc g() {}", ["static if a {f}", "g"]),
        ("static if a {\n    func f() {}\n} else {\n    struct S\n    func f() {}\n}", ["static if a {f} else {S; f}"]),
        (
            "static if a { func f() {} } else static if b { func g() {} } else { func h() {} }",
            ["static if a {f} else static if b {g} else {h}"],
        ),
        ("static if a {\n    static if b {}\n}", ["static if a {static if b {}}"]),
        ("static if a {} else {\n    static if b {}\n}", ["static if a {} else {static if b {}}"]),
        ("static if a {} else {}", ["static if a {} else {}"]),
    ])
    func `a file's 'static if' holds its condition, each branch's items, and any 'else static if' after it`(
        source: String, expected: [String],
    ) {
        let (file, diagnostics) = parseSource(source)
        #expect(diagnostics.isEmpty)
        #expect(summaries(of: file.items, in: source) == expected)
    }

    @Test func `a function body's 'static if' is a statement that holds its condition and each branch's block`() {
        let source = "func f() {\n    static if a { g() } else static if b { h()\n    i() } else {}\n}"
        let (file, diagnostics) = parseSource(source)
        #expect(diagnostics.isEmpty)
        guard case .staticIf(let outer) = file.firstFunctionBody?.statements.first?.kind,
              case .staticIf(let inner)? = outer.otherwise, case .branch(let last)? = inner.otherwise else {
            Issue.record("expected a function whose body is a 'static if' with an 'else static if'")
            return
        }
        #expect(text(of: outer.condition, in: source) == "a")
        #expect(outer.then.statements.count == 1)
        #expect(text(of: inner.condition, in: source) == "b")
        #expect(inner.then.statements.count == 2)
        #expect(last.statements.count == 0)
    }

    @Test(arguments: [
        ("static struct S", [ErrorCode.missingStaticIf(found: .token("struct"))]),
        ("func f() {\n    static let x = 1\n}", [.missingStaticIf(found: .token("let"))]),
        ("static if a {\n    let x = 1\n}", [.missingDeclaration(keywords: .inFile, found: .token("let"))]),
        ("static if a {} else if b {}", [.missingBlock(found: .token("if"))]),
        // The braces of a declaration after a missing `{` hold no branch.
        ("static if a func f() { g() }", [.missingBlock(found: .token("func"))]),
        ("static if a init() { g() }", [.missingBlock(found: .token("init"))]),
        ("static if a deinit { g() }", [.missingBlock(found: .token("deinit"))]),
        ("static if a extension S { g() }", [.missingBlock(found: .token("extension"))]),
        ("static if a {} else extern(c) struct S { g() }", [.missingBlock(found: .token("extern"))]),
        ("static if a = b func f() { g() }", [.missingBlock(found: .token("="))]),
        ("static if a {} else if b {} struct S { g() }", [.missingBlock(found: .token("if"))]),
        ("static if a {} else static b {} enum E { g() }", [.missingStaticIf(found: .token("b"))]),
        ("static if a {\n    func f() {}", [.unclosedBlock(found: .endOfFile)]),
        ("struct S {\n    static if a {}\n}", [.missingFuncAfterModifier(modifier: "static", found: .token("if"))]),
    ])
    func `malformed 'static if's`(source: String, expected: [ErrorCode]) {
        #expect(errors(source) == expected)
    }

    @Test func `'static' in a struct's body before anything but 'func' says what it expected`() {
        let diagnostics = parseSource("struct S {\n    static if a {}\n}").diagnostics
        #expect(diagnostics.map(\.description) == ["2:12: error[E0143]: expected 'func' after 'static', found 'if'"])
    }

    @Test func `a 'static if' whose condition fails to parse keeps its branches, and is reported`() {
        let source = "static if a == {\n    func f() {}\n} else {\n    func g() {}\n}"
        let (file, diagnostics) = parseSource(source)
        #expect(diagnostics.map(\.code) == [.missingExpression(found: .token("{"))])
        #expect(summaries(of: file.items, in: source) == ["static if failed {f} else {g}"])
    }

    @Test(arguments: [
        ("static if a {\n    func f() {}\n} else if b {}\nfunc h() {}", ["failed static if {f}", "h"]),
        ("static if a {} else if b {\n    func f() {}\n}\nfunc h() {}", ["failed static if {f}", "h"]),
        ("static if a = b {\n    func f() {}\n} else {\n    func g() {}\n}", ["failed static if {f; g}"]),
        ("static if a {} else static b {\n    func f() {}\n}\nfunc h() {}", ["failed static if {f}", "h"]),
        ("static if a {} else static {\n    func f() {}\n}\nfunc h() {}", ["failed static if {f}", "h"]),
        ("static if a\nfunc h() {}", ["failed static if {}", "h"]),
        ("static if a func f() {}\nfunc h() {}", ["failed static if {}", "h"]),
        // A keyword after a `.` names a member, and begins no declaration outside the branches.
        ("static if a = S.init(b: 1) {\n    func f() {}\n} else {\n    func g() {}\n}", ["failed static if {f; g}"]),
        ("static if a {} else if b = S.deinit() {\n    func f() {}\n}\nfunc h() {}", ["failed static if {f}", "h"]),
        // One with more after it on its line fails whole.
        ("static if a {\n    func f() {}\n} else static if b {\n    func g() {}\n} else {\n    struct S\n} func h() {}",
         ["failed static if {f; g; S}"]),
        // Without its `if`, a `static` starts no `static if`, and the declaration after it still parses.
        ("static struct S\nfunc h() {}", ["S", "h"]),
    ])
    func `a file's 'static if' that fails keeps the items read before the error`(source: String, expected: [String]) {
        let (file, diagnostics) = parseSource(source)
        #expect(!diagnostics.isEmpty)
        #expect(summaries(of: file.items, in: source) == expected)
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
