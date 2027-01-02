import RayoSyntax
import Testing

struct NewlineTests {
    @Test("a Windows line ending separates statements and advances one line")
    func windowsLineEnding() throws {
        let (lexed, diagnostics) = tokenize("a\r\nb")
        #expect(diagnostics.isEmpty)
        #expect(lexed.map(\.kind) == [.identifier("a"), .newline, .identifier("b"), .eof])

        // The second statement starts after both bytes of the line ending.
        let second = try #require(lexed.first { $0.kind == .identifier("b") })
        #expect(second.location.start.line == 2)
        #expect(second.location.start.column == 1)
        #expect(second.location.start.offset == 3)
    }

    @Test("a line that ends in a binary operator continues")
    func binaryOperatorContinues() {
        #expect(tokens("let total = base +\n    bonus * 2") == ["let", "total", "=", "base", "+", "bonus", "*", "2"])
        #expect(tokens("let ok = a >\n    b") == ["let", "ok", "=", "a", ">", "b"])
        #expect(tokens("for i in a ..<\n    b") == ["for", "i", "in", "a", "..<", "b"])
    }

    @Test("inside '(', newlines are whitespace")
    func parenthesesIgnoreNewlines() {
        #expect(tokens("f(\n    a,\n    3\n)\nx") == ["f", "(", "a", ",", "3", ")", "⏎", "x"])
    }

    @Test("inside '{' the other rules apply")
    func bracesKeepNewlines() {
        #expect(tokens("f({ a\nb })") == ["f", "(", "{", "a", "⏎", "b", "}", ")"])
    }

    @Test("a line that starts with 'else' joins the one above")
    func elseJoins() {
        #expect(tokens("if ready { start() }\nelse { wait() }") ==
            ["if", "ready", "{", "start", "(", ")", "}", "else", "{", "wait", "(", ")", "}"])
    }

    @Test func `a line that starts with 'where' joins the one above`() {
        #expect(tokens("for e in xs\n    where e { f }") == ["for", "e", "in", "xs", "where", "e", "{", "f", "}"])
        #expect(tokens("when e { .a\nwhere b {} }") == ["when", "e", "{", ".", "a", "where", "b", "{", "}", "}"])
    }

    @Test func `a line that starts with '.' joins the one above`() {
        #expect(tokens("let hp = e\n    .hp") == ["let", "hp", "=", "e", ".", "hp"])
    }

    @Test("';' separates statements on one line")
    func semicolon() {
        #expect(tokens("x = 1; y = 2") == ["x", "=", "1", ";", "y", "=", "2"])
    }

    @Test("a line that starts with '-' starts a new statement")
    func minusStartsStatement() {
        #expect(tokens("let a = b\n-c") == ["let", "a", "=", "b", "⏎", "-", "c"])
    }

    @Test("a line that starts with another binary operator joins the one above")
    func binaryOperatorJoins() {
        #expect(tokens("let a = b\n* c") == ["let", "a", "=", "b", "*", "c"])
        #expect(tokens("let a = b\n>= c") == ["let", "a", "=", "b", ">=", "c"])
    }

    // Each could begin a range that has no lower bound.
    @Test(arguments: ["..<", "..."])
    func `a line that starts with a range operator starts a new statement, but not inside parentheses`(op: String) {
        #expect(tokens("let r = a\n\(op) c") == ["let", "r", "=", "a", "⏎", op, "c"])
        #expect(tokens("let r = (a\n\(op) c)") == ["let", "r", "=", "(", "a", op, "c", ")"])
    }

    @Test func `a line that ends in ',' runs on into the next, where the list goes on`() {
        #expect(tokens("let a = 1,\n    b = 2") == ["let", "a", "=", "1", ",", "b", "=", "2"])
        #expect(tokens("case a,\n\n    // The last one.\n    b\nx") == ["case", "a", ",", "b", "⏎", "x"])
        #expect(tokens("when e { .a,\n.b {} }") == ["when", "e", "{", ".", "a", ",", ".", "b", "{", "}", "}"])
    }

    @Test(arguments: [
        "Self", "self", "true", "false", "nil", "copy", "consume", "mutable", "unsafe", "try", "await", "alloc",
        "if", "when",
    ])
    func `a list goes on after ',' with an item that starts with a keyword`(keyword: String) {
        #expect(tokens("a,\n\(keyword)") == ["a", ",", keyword])
    }

    @Test(arguments: ["let", "var", "ref", "case", "func", "struct", "return", "for", "guard", "defer", "import"])
    func `a line that starts a declaration or a statement goes on with no list`(keyword: String) {
        #expect(tokens("a,\n\(keyword)") == ["a", ",", "⏎", keyword])
    }

    @Test("a line continues after '=', '->' and '{', and before '->' and '{'")
    func otherContinuations() {
        #expect(tokens("x =\n1") == ["x", "=", "1"])
        #expect(tokens("x +=\n1") == ["x", "+=", "1"])
        #expect(tokens("func f()\n-> Int {\nx\n}") == ["func", "f", "(", ")", "->", "Int", "{", "x", "⏎", "}"])
        #expect(tokens("if a\n{ b }") == ["if", "a", "{", "b", "}"])
    }

    @Test(arguments: [
        ["func", "f"], ["static", "func", "f"], ["extern", "(", "c", ")", "func", "f"], ["init", "("],
        ["mutating", "init", "("], ["deinit", "{"], ["struct", "S"], ["enum", "E"], ["extension", "E"],
        // A modifier that isn't built yet starts a declaration too, and so do an enum's 'case' and a 'static if'.
        ["private", "func", "f"], ["public", "init", "("], ["static", "unsafe", "func", "f"],
        ["public", "extern", "(", "c", ")", "func", "f"], ["case", "a"], ["static", "if", "a"],
    ])
    func `a line that ends in '->', '=' or an operator doesn't run on into a declaration`(declaration: [String]) {
        let next = declaration.joined(separator: " ")
        for end in ["->", "=", "+"] {
            #expect(tokens("a \(end)\n\n\(next)") == ["a", end, "⏎"] + declaration)
        }
    }

    @Test func `a line that ends in '->' or '=' runs on into a modifier that no declaration follows`() {
        for end in ["->", "="] {
            #expect(tokens("a \(end)\nconsuming b") == ["a", end, "consuming", "b"])
            #expect(tokens("a \(end)\nextern(c) b") == ["a", end, "extern", "(", "c", ")", "b"])
            #expect(tokens("a \(end)\nunsafe b") == ["a", end, "unsafe", "b"])
            #expect(tokens("a \(end)\nif b") == ["a", end, "if", "b"])
        }
    }

    @Test func `inside '[', newlines are whitespace, and a line that ends in '[' runs on`() {
        #expect(tokens("let a = [\n    1,\n    2\n]\nx") == ["let", "a", "=", "[", "1", ",", "2", "]", "⏎", "x"])
        #expect(tokens("let a = [{ b\nc }]") == ["let", "a", "=", "[", "{", "b", "⏎", "c", "}", "]"])
    }

    @Test("blank lines and comments collapse into one newline")
    func blankLines() {
        #expect(tokens("a\n\n// note\n\nb") == ["a", "⏎", "b"])
        #expect(tokens("\n\na") == ["a"])
    }
}
