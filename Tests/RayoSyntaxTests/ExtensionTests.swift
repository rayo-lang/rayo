import RayoDiagnostics
import RayoSyntax
import RayoSyntaxTestSupport
import Testing

/// What an extension among `source`'s declarations holds, the names of the declarations, and what parsing reports.
private func parsed(_ source: String) -> (extensions: [ExtensionDecl], names: [String?], errors: [String]) {
    let (file, diagnostics) = parseSource(source)
    let extensions = file.declarations.compactMap { declaration in
        guard case .extension(let parsed) = declaration.kind else {
            return nil as ExtensionDecl?
        }
        return parsed
    }
    return (extensions, file.declarations.map(\.name), diagnostics.map(\.description))
}

/// Where parsing reports each error in `source`, and the error's code.
private func reported(_ source: String) -> [String] {
    parseSource(source).diagnostics.map { diagnostic in
        let start = diagnostic.range.map { "\($0.start.line):\($0.start.column)" } ?? "nowhere"
        return "\(start) \(diagnostic.code.identifier)"
    }
}

struct `An 'extension'` {
    @Test func `names a type, and holds the members that a type's body holds`() throws {
        let (extensions, names, errors) = parsed("""
            extension Int {
                func doubled() -> Int { self * 2 }
                static func cap() -> Int { 5 }
                mutating func grow() { self += 1 }
                init(_ b: Bool) { self = if b { 1 } else { 0 } }
                deinit {}
            }
            func f() {}
            """)
        #expect(errors.isEmpty)
        #expect(names == [nil, "f"])

        // The type is written as any other is, and each member keeps its place.
        let parsed = try #require(extensions.first)
        #expect(parsed.type.spelling == "Int")
        #expect(parsed.conformances.isEmpty)
        #expect(parsed.members.map(\.name) == ["doubled", "cap", "grow", nil, nil])
    }

    @Test(arguments: [("[4 of Int]", "[4 of Int]"), ("*Int", "*Int"), ("Self", "Self"), ("()", "()")])
    func `may name a type of any form, which is left to be checked`(written: String, spelling: String) {
        let (extensions, _, errors) = parsed("extension \(written) {}")
        #expect(errors.isEmpty)
        #expect(extensions.map(\.type.spelling) == [spelling])
    }

    @Test func `with a 'where' clause gives one error, and keeps its members`() {
        let (extensions, names, errors) = parsed("extension S where Self: Copyable {\n    func f() {}\n}\nfunc g() {}")
        #expect(errors == ["1:13: error[E0161]: a 'where' clause isn't supported yet"])
        #expect(extensions.map { $0.members.map(\.name) } == [["f"]])
        #expect(names == [nil, "g"])
    }

    @Test(arguments: [("case b", ["b"]), ("case b, c(Int)", ["b", "c"]), ("case b(Int", ["b"]), ("case", [])])
    func `can't hold a case, which gives one error and keeps its names, and the member after it still parses`(
        line: String,
        names: [String],
    ) {
        let (extensions, _, errors) = parsed("extension E {\n    \(line)\n    func f() {}\n}")
        #expect(errors == ["2:5: error[E0162]: an extension can't add a case; declare it in the enum's body"])
        #expect(extensions.map { $0.members.map(\.names) } == [[names, ["f"]]])
    }

    @Test(arguments: ["var a: Int", "let a = 1"])
    func `can't hold a stored field, which gives one error and keeps its name, and the member after it still parses`(
        line: String,
    ) {
        let (extensions, _, errors) = parsed("extension S {\n    \(line)\n    func f() {}\n}")
        #expect(errors.count == 1)
        #expect(extensions.map { $0.members.map(\.name) } == [["a", "f"]])
    }

    @Test(arguments: [
        ("extension {\n    func f() {}\n}", "1:11: error[E0109]: expected a type, found '{'"),
        ("extension S", "1:12: error[E0110]: expected '{' to begin a block, found a newline"),
        ("extension S: {\n    func f() {}\n}", "1:14: error[E0109]: expected a type, found '{'"),
        ("extension S<Int> {\n    func f() {}\n}", "1:12: error[E0110]: expected '{' to begin a block, found '<'"),
        ("extension S {} 1", "1:16: error[E0105]: expected a newline or ';' after the declaration, found '1'"),
    ])
    func `that fails gives one error, and the declaration after it still parses`(source: String, error: String) throws {
        // Read the extension that fails, and the function after it.
        let (file, diagnostics) = parseSource("\(source)\nfunc g() {}")

        // The tree keeps that an extension failed there.
        #expect(diagnostics.map(\.description) == [error])
        #expect(file.declarations.map(\.name) == [nil, "g"])
        guard case .failedExtension? = file.declarations.first?.kind else {
            Issue.record("the extension parsed")
            return
        }
    }

    @Test(arguments: [
        ("extension S: {\nBODY\n}", "S"), ("extension S<Int> {\nBODY\n}", "S"), ("extension S {\nBODY\n} 1", "S"),
        ("extension S where T {\nBODY\n} 1", "S"),
        ("extension {\nBODY\n}", nil), ("extension: S {\nBODY\n}", nil),
        // What follows the type leaves open which type the header means.
        ("extension S, T {\nBODY\n}", nil), ("extension S.T {\nBODY\n}", nil),
    ] as [(String, String?)])
    func `that fails keeps the type it names and the members it holds`(source: String, type: String?) throws {
        let body = "func f() {}\nfunc g(x) {}\ninit() {}"
        let file = parseSource(source.replacing("BODY", with: body)).file
        guard case .failedExtension(let failed)? = file.declarations.first?.kind else {
            Issue.record("the extension parsed")
            return
        }
        #expect(failed.type?.spelling == type)
        #expect(failed.members.map(\.name) == ["f", "g", nil])
    }

    @Test func `reports the errors in its body, also after a header that failed`() {
        let source = "extension S: where Self: Copyable {\n    func f() { 1 + }\n}"
        #expect(reported(source) == ["1:14 E0109", "2:20 E0115"])
    }

    @Test func `begins the next declaration after one that no keyword begins`() {
        let (extensions, _, errors) = parsed("let id = 1\nextension S {}")
        #expect(errors == [
            "1:1: error[E0104]: expected 'func', 'struct', 'enum', 'extension' or 'extern' to begin a declaration, "
                + "found 'let'",
        ])
        #expect(extensions.count == 1)
    }

    @Test(arguments: [
        ("struct S(let a: Int\nextension S {}\n)", ["1:20 E0125", "3:1 E0104"]),
        ("struct S(let a: Int,\nextension S: P { func f() {} }\nfunc g() {}", ["1:21 E0123"]),
    ])
    func `begins a declaration at the start of a line, where a bracket before it is never closed`(
        source: String,
        expected: [String],
    ) {
        #expect(reported(source) == expected)
    }

    @Test func `is still a member's name after a '.'`() {
        let (_, names, errors) = parsed("func f() {\n    _ = S.extension(a: 1)\n}")
        #expect(errors.isEmpty)
        #expect(names == ["f"])
    }
}
