import RayoDiagnostics
import RayoSource
import Testing
import RayoSyntax

/// The digits of each float literal among the tokens of `source`, in source order.
private func floats(_ source: String) -> [String] {
    tokenize(source).tokens.compactMap { token in
        if case .floatLiteral(let digits) = token.kind {
            digits
        } else {
            nil
        }
    }
}

struct TokenTests {
    @Test("integer literals, with radix prefixes and separators")
    func integers() {
        #expect(tokens("0 42 1_000 0xFF 0b1010 0o17") == ["0", "42", "1000", "255", "10", "15"])
    }

    @Test func `an integer literal holds any magnitude, and one past 64 bits keeps its digits`() {
        #expect(tokens("-9223372036854775808") == ["-", "9223372036854775808"])
        #expect(tokens("18446744073709551615") == ["18446744073709551615"])
        #expect(tokens("18_446_744_073_709_551_616") == ["18446744073709551616"])
        #expect(tokens("0x1_0000_0000_0000_00aF") == ["0x100000000000000af"])
    }

    @Test func `a float literal is digits with a fraction, an exponent or both, and keeps them without separators`() {
        #expect(floats("0.5 1_000.25 1e3 2.5e-3 1E+2 0.1_5") == ["0.5", "1000.25", "1e3", "2.5e-3", "1E+2", "0.15"])
        #expect(floats("18446744073709551616.0") == ["18446744073709551616.0"])
    }

    @Test func `one or more '_' may stand between any two digits of a number literal`() {
        #expect(tokens("1__0 0xFF_FF 0b1_0 0o1_7") == ["10", "65535", "2", "15"])
        #expect(floats("1_0.2_5e1_0 1e-1_0") == ["10.25e10", "1e-10"])
    }

    @Test(arguments: [
        "1_", "1__", "1_.5", "1.5_", "1.5_e3", "1_e3", "1e3_", "1e_3", "1e-_3", "0x_1", "0xF_", "0b_1", "0o7_",
    ])
    func `a '_' that has no digit on one side is reported, and the error covers the literal`(literal: String) {
        let source = "let x = \(literal)"
        #expect(lexErrors(source) == [.misplacedDigitSeparator])
        #expect(lexCoveredText(source) == [literal])
        #expect(tokenize(source).tokens.dropLast().last?.kind == .invalid)
    }

    @Test func `a number before a range operator, or after the '.' of a member, is an integer`() {
        #expect(tokens("0..<3 0...3") == ["0", "..<", "3", "0", "...", "3"])
        #expect(tokens("t.0.1") == ["t", ".", "0", ".", "1"])
        #expect(floats("0..<3 0...3 t.0.1 1.max 1._a") == [])
    }

    @Test("the longest operator wins")
    func longestMatch() {
        #expect(tokens("a>=b -> c += d <= e != f") == ["a", ">=", "b", "->", "c", "+=", "d", "<=", "e", "!=", "f"])
        #expect(tokens("a>b") == ["a", ">", "b"])
    }

    @Test(arguments: Punct.allCases)
    func `each punctuation lexes as one token, however close the words around it`(punct: Punct) {
        let (lexed, _) = tokenize("a\(punct.rawValue)b")
        #expect(lexed.map(\.kind) == [.identifier("a"), .punct(punct), .identifier("b"), .eof])
    }

    @Test(arguments: Punct.allCases)
    func `each punctuation lexes as one token at the end of the file`(punct: Punct) {
        let (lexed, _) = tokenize("a\(punct.rawValue)")
        #expect(lexed.map(\.kind) == [.identifier("a"), .punct(punct), .eof])
    }

    @Test(arguments: Keyword.allCases)
    func `each keyword lexes as a keyword, and a word one letter longer or shorter as an identifier`(
        keyword: Keyword,
    ) {
        let longer = keyword.rawValue + "s"
        let shorter = String(keyword.rawValue.dropLast())
        let (lexed, _) = tokenize("\(keyword.rawValue) \(longer) \(shorter)")
        #expect(lexed.map(\.kind) == [.keyword(keyword), .identifier(longer), .identifier(shorter), .eof])
    }

    @Test func `a '.' is a token of its own, between a value and its member`() {
        #expect(tokens("e.hp.max") == ["e", ".", "hp", ".", "max"])
    }

    @Test func `keywords and identifiers`() {
        let (lexed, _) = tokenize("let borrows copy consume struct self mutable owned mutating ref")
        #expect(lexed.map(\.kind) == [
            .keyword(.let), .identifier("borrows"), .keyword(.copy), .keyword(.consume), .keyword(.struct),
            .keyword(.`self`), .keyword(.mutable), .identifier("owned"), .keyword(.mutating), .keyword(.ref), .eof,
        ])
    }

    @Test func `'Self' is a keyword, apart from 'self'`() {
        let (lexed, _) = tokenize("Self self Selfish consuming")
        #expect(lexed.map(\.kind) == [
            .keyword(.Self), .keyword(.`self`), .identifier("Selfish"), .keyword(.consuming), .eof,
        ])
    }

    @Test func `a '&' is a token of its own, and '&&' stays one token`() {
        #expect(tokens("f(&x) && y") == ["f", "(", "&", "x", ")", "&&", "y"])
    }

    @Test("comments nest")
    func nestedComments() {
        #expect(tokens("a /* x /* y */ z */ b") == ["a", "b"])
        #expect(lexErrors("a /* x") == [.unterminatedBlockComment])
    }

    @Test("a malformed number literal is reported, and the error covers the literal", arguments: [
        ("let x = 12ab", ErrorCode.invalidDigit(digit: "a", base: "decimal"), "12ab"),
        ("let x = 0x", .missingDigits(prefix: "0x"), "0x"),
        ("let x = 1e", .missingDigits(prefix: "1e"), "1e"),
        ("let x = 1.5e+", .missingDigits(prefix: "1.5e+"), "1.5e+"),
        ("let x = 1e_", .missingDigits(prefix: "1e"), "1e_"),
        ("let x = 1ex", .missingDigits(prefix: "1e"), "1ex"),
        ("let x = 1.5ab", .invalidDigit(digit: "a", base: "decimal"), "1.5ab"),
        ("let x = 1_a", .invalidDigit(digit: "a", base: "decimal"), "1_a"),
        ("let x = 1e3a", .invalidDigit(digit: "a", base: "decimal"), "1e3a"),
    ])
    func errors(source: String, expected: ErrorCode, literal: String) {
        #expect(lexErrors(source) == [expected])
        #expect(lexCoveredText(source) == [literal])
    }

    @Test(arguments: [
        ("12ab", "'a' isn't a digit in decimal"),
        ("0b102", "'2' isn't a digit in binary"),
        ("0o18", "'8' isn't a digit in octal"),
        ("0xfg", "'g' isn't a digit in hexadecimal"),
        ("0x", "expected digits after '0x'"),
        ("0b_", "expected digits after '0b'"),
        ("1_", "a '_' goes only between two digits"),
        ("a /* x /* y */", "the block comment has no closing '*/'"),
    ])
    func `a lexing error's message names what is wrong with the text`(source: String, message: String) {
        #expect(tokenize(source).diagnostics.map(\.code.message) == [message])
    }

    @Test("a character outside the grammar lexes as an unexpected character, which the parser reports", arguments: [
        "#", "?", "$", "`", "é",
    ])
    func unexpected(character: Unicode.Scalar) {
        let (lexed, diagnostics) = tokenize("a \(character) b")
        #expect(diagnostics.isEmpty)
        #expect(lexed.map(\.kind) == [.identifier("a"), .unexpected(character), .identifier("b"), .eof])
    }

    @Test("a '\"' is one unexpected token up to its closing '\"' on the line, escaped quotes included",
          arguments: [
        ("a \"x} y\" b", "\"x} y\""),
        ("a \"x\\\"}\" b", "\"x\\\"}\""),
        ("a \"x}\nb", "\"x}"),
    ])
    func quoted(source: String, quoted: String) throws {
        // The lexer reports nothing; the parser reports the `"`.
        let (lexed, diagnostics) = tokenize(source)
        #expect(diagnostics.isEmpty)

        // The token after `a` is the `"`, and it covers the quoted text.
        let token = try #require(lexed.dropFirst().first)
        #expect(token.kind == .unexpected("\""))
        let text = Array(source.utf8)[token.location.start.offset..<token.location.end.offset]
        #expect(String(decoding: text, as: UTF8.self) == quoted)

        #expect(lexed.last(where: { $0.kind != .eof })?.kind == .identifier("b"))
    }

    @Test("a column counts characters, not bytes")
    func columns() {
        let (lexed, _) = tokenize("é é")
        #expect(lexed.map(\.location.start.column) == [1, 3, 4])
    }

    @Test func `a byte order mark that starts the file is skipped, and takes no column`() {
        let (lexed, diagnostics) = tokenize("\u{FEFF}a é")
        #expect(diagnostics.isEmpty)
        #expect(lexed.map(\.kind) == [.identifier("a"), .unexpected("é"), .eof])
        #expect(lexed.map(\.location.start.column) == [1, 3, 4])

        // Its bytes stay in the file, so each offset counts them.
        #expect(lexed.map(\.location.start.offset) == [3, 5, 7])
    }

    @Test func `a file of nothing but a byte order mark is empty`() {
        #expect(tokenize("\u{FEFF}").tokens.map(\.kind) == [.eof])
        #expect(tokenize("\u{FEFF}\n// Nothing yet.\n").tokens.map(\.kind) == [.eof])
    }

    @Test(arguments: [
        ("\u{FEFF}\u{FEFF}a", 1),
        (" \u{FEFF}a", 2),
        ("a\u{FEFF}b", 2),
        ("a\n\u{FEFF}b", 1),
    ])
    func `a byte order mark anywhere else is an unexpected character`(source: String, column: Int) {
        let marks = tokenize(source).tokens.filter { $0.kind == .unexpected("\u{FEFF}") }
        #expect(marks.map(\.location.start.column) == [column])
    }

    @Test func `the byte that breaks a file's UTF-8 is found after a byte order mark`() throws {
        let (file, diagnostics) = SourceFile(bytes: [0xEF, 0xBB, 0xBF, 0x61, 0xFF]).tokenize()
        #expect(file == nil)
        let start = try #require(diagnostics.first?.range?.start)
        #expect((start.column, start.offset) == (2, 4))
    }
}

/// The codes of the errors the lexer reports for `source`.
private func lexErrors(_ source: String) -> [ErrorCode] {
    tokenize(source).diagnostics.map(\.code)
}

/// The source text each error the lexer reports for `source` covers.
private func lexCoveredText(_ source: String) -> [String] {
    let bytes = Array(source.utf8)
    return tokenize(source).diagnostics.map { diagnostic in
        guard let range = diagnostic.range else {
            preconditionFailure("lexer errors refer to a source location")
        }
        return String(decoding: bytes[range.start.offset..<range.end.offset], as: UTF8.self)
    }
}
