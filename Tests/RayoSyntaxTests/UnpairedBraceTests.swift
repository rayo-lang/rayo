import RayoDiagnostics
import RayoSource
import RayoSyntax
import Testing

/// Parses `text`, and gives whether it has a syntax tree, and its errors.
private func parse(_ text: String) -> (hasTree: Bool, errors: [Diagnostic]) {
    let (file, diagnostics) = SourceFile(bytes: Array(text.utf8)).parse()
    return (file != nil, diagnostics)
}

/// The errors of `text`, each as the compiler prints it.
private func messages(_ text: String) -> [String] {
    parse(text).errors.map(\.description)
}

/// The errors of `text`, each as its line, its column and its code.
private func errors(_ text: String) -> [String] {
    parse(text).errors.map { error in
        let place = error.range.map { "\($0.start.line):\($0.start.column)" } ?? "nowhere"
        return "\(place) \(error.code.identifier)"
    }
}

struct `A file whose braces don't pair` {
    /// Declarations that parse on their own, and would each be an error in a body that is never closed.
    private static let after = "\nfunc later() {}\nstruct Last(var x: Int)\nfunc last() { later() }\n"

    // There is one source for each construct that has a body, whose braces are marked with `«` and `»`.
    @Test(arguments: [
        // Declarations.
        ("func f() «\n    g()\n»",
         "1:10 E0110", "4:1 E0157", "4:1 E0103"),
        ("struct S {\n    init() «\n        g()\n    »\n    func a() {}\n}",
         "2:12 E0110", "5:5 E0157", "7:1 E0103"),
        ("struct S {\n    deinit «\n        g()\n    »\n    func a() {}\n}",
         "2:12 E0110", "5:5 E0157", "7:1 E0103"),
        ("extension S «\n    func a() {}\n»",
         "1:13 E0110", "7:1 E0111", "4:1 E0103"),
        ("struct S «\n    func a() {}\n»",
         "3:1 E0103", "7:1 E0126", "4:1 E0103"),
        ("enum E «\n    case a\n»",
         "1:8 E0110", "7:1 E0111", "4:1 E0103"),
        ("static if a «\n    func b() {}\n»",
         "1:13 E0110", "7:1 E0111", "4:1 E0103"),
        ("static if a {} else «\n    func b() {}\n»",
         "1:21 E0110", "7:1 E0111", "4:1 E0103"),
        ("static if a {} else static if b «\n    func c() {}\n»",
         "1:33 E0110", "7:1 E0111", "4:1 E0103"),

        // Statements.
        ("func f() {\n    if a «\n        g()\n    »\n    g()\n}",
         "2:10 E0110", "7:1 E0157", "6:5 E0104"),
        ("func f() {\n    if a {} else «\n        g()\n    »\n    g()\n}",
         "2:18 E0110", "7:1 E0157", "6:5 E0104"),
        ("func f() {\n    if a {} else if b «\n        g()\n    »\n    g()\n}",
         "2:23 E0110", "7:1 E0157", "6:5 E0104"),
        ("func f() {\n    while a «\n        g()\n    »\n    g()\n}",
         "2:13 E0110", "7:1 E0157", "6:5 E0104"),
        ("func f() {\n    for i in a «\n        g()\n    »\n    g()\n}",
         "2:16 E0110", "7:1 E0157", "6:5 E0104"),
        ("func f() {\n    static if a «\n        g()\n    »\n    g()\n}",
         "2:17 E0110", "7:1 E0157", "6:5 E0104"),
        ("func f() {\n    static if a {} else «\n        g()\n    »\n    g()\n}",
         "2:25 E0110", "7:1 E0157", "6:5 E0104"),
        ("func f() {\n    static if a {} else static if b «\n        g()\n    »\n    g()\n}",
         "2:37 E0110", "7:1 E0157", "6:5 E0104"),
        ("func f() {\n    unsafe «\n        g()\n    »\n    g()\n}",
         "2:12 E0115", "7:1 E0157", "6:5 E0104"),

        // Expressions.
        ("func f() {\n    let x = unsafe «\n        1\n    »\n    g()\n}",
         "2:20 E0115", "7:1 E0157", "6:5 E0104"),
        ("func f() {\n    let x = if a «\n        1\n    » else { 2 }\n    g()\n}",
         "2:18 E0110", "4:6 E0112", "5:3 E0105"),
        ("func f() {\n    when a «\n        .b { 1 }\n    »\n    g()\n}",
         "3:16 E0110", "5:5 E0149", "6:5 E0104"),
        ("func f() {\n    when a «\n        .b { 1 }\n        else { 2 }\n    »\n    g()\n}",
         "3:16 E0110", "6:5 E0111", "7:5 E0104"),
        ("func f() {\n    when a {\n        .b «\n            g()\n        »\n        else { 2 }\n    }\n}",
         "3:12 E0110", "6:9 E0112", "7:9 E0112"),
        ("func f() {\n    when a {\n        .b { 1 }\n        else «\n            g()\n        »\n    }\n}",
         "4:14 E0110", "9:1 E0157", "9:1 E0103"),
    ])
    func `gives one error, at the first place that doesn't parse`(
        marked: String,
        unopened: String,
        unclosed: String,
        closedTwice: String,
    ) {
        // Write the body with the braces `opening` and `closing`.
        func source(_ opening: String, _ closing: String) -> String {
            marked.map { $0 == "«" ? opening : $0 == "»" ? closing : String($0) }.joined()
        }
        #expect(errors(source("{", "}") + Self.after) == [])

        // Leave out the `{`, leave out the `}`, and write the `}` twice.
        for (text, expected) in [
            (source("", "}"), unopened), (source("{", ""), unclosed), (source("{", "}\n}"), closedTwice),
        ] {
            #expect(errors(text + Self.after) == [expected], "\(text)")
            #expect(errors(text + String(repeating: Self.after, count: 5)).count == 1, "\(text)")
        }
    }

    @Test func `says that a statement or a '}' was expected where a declaration follows an unclosed body`() {
        #expect(messages("func g() {\n    if true {\n        print(1)\n}\nfunc h() {}\nstruct P(var x: Int)") == [
            "5:1: error[E0157]: expected a statement or '}', found 'func'",
        ])
    }

    @Test(arguments: [
        // The parser finds each of the first two, and the lexer each of the others.
        ("func f() {\n    let = 1\n    0x\n", "2:9 E0113"),
        ("}\nfunc f() { 0x }", "1:1 E0103"),
        ("func f() {\n    0x\n    let = 1\n", "2:5 E0004"),
        ("func f() {\n    0x\n}\n}\n", "2:5 E0004"),
        ("0x {\n0b\n", "1:1 E0004"),
    ])
    func `gives the error that comes first in it, whichever stage finds it`(text: String, expected: String) {
        #expect(errors(text) == [expected])
    }

    @Test(arguments: ["struct S\nfunc f(x: Self) {}\n}", "func f() {", "}\nfunc f() {}", "}{", "0x {"])
    func `has no tree, since nothing says what holds what`(text: String) {
        #expect(!parse(text).hasTree)
    }
}

struct `A file whose braces pair` {
    @Test func `keeps its tree and gives each of its errors`() {
        let text = "func f() {\n    let = 1\n}\nfunc g() {\n    let = 2\n}"
        #expect(parse(text).hasTree)
        #expect(errors(text) == ["2:9 E0113", "5:9 E0113"])
    }

    @Test func `though it lacks one brace and has another too many, gives each of its errors`() {
        let text = "func f() {\n    if a {\n        g()\n}\nfunc h() {}\n}\nfunc g() {\n    let = 2\n}"
        #expect(parse(text).hasTree)
        #expect(errors(text) == ["5:1 E0157", "8:9 E0113"])
    }

    @Test func `gives no error at the '}' of a function whose 'when' holds a declaration`() {
        #expect(errors("func f() {\n    when a {\n        .b 1\n        func g() {}\n    }\n}\nfunc h() {}") == [
            "3:12 E0110", "4:9 E0115",
        ])
    }
}
