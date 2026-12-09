public import RayoDiagnostics
public import RayoSource

/// A recursive-descent parser. It reports what it can't parse and recovers at the next statement, parameter or field,
/// so one run lists every syntax error, after the lexer's.
public struct Parser: ~Copyable {
    /// The `ErrorCode` case of a syntax error, which takes what the parser found where it expected something
    /// else.
    typealias ErrorCase = (FoundToken) -> ErrorCode

    /// How many levels deep expressions and blocks may nest, counted together, each block inside a function body a
    /// level. The stages after parsing walk them by recursing into their parts, so this bounds the stack they need.
    public static let nestingLevelLimit = 10_000

    /// The source, as UTF-8.
    let bytes: [UInt8]
    let tokens: [Token]
    /// The index of the current token.
    private(set) var position = 0
    /// How many levels deep, inside the function body or the declaration around it, the part being parsed lies.
    var depth = 0
    /// How many levels deep, inside the function body or the declaration around it, the deepest part parsed so far
    /// lies. An `if` measures by it how deep its blocks nest.
    var deepestLevel = 0
    /// How many struct bodies, each inside the one before, the part being parsed lies in.
    var structBodyDepth = 0
    /// How many array types, each the element of the one before, the part being parsed lies in.
    var arrayTypeDepth = 0
    private var diagnostics: [Diagnostic]

    /// A parser of `bytes`, held as UTF-8, which lex to `tokens`, at the first token, with the lexer's errors,
    /// `lexerErrors`, as the first diagnostics.
    private init(_ bytes: consuming [UInt8], tokens: consuming [Token], lexerErrors: consuming [Diagnostic]) {
        self.bytes = bytes
        self.tokens = tokens
        diagnostics = lexerErrors
    }

    public static func parse(_ source: borrowing String) -> (file: SourceFile, diagnostics: [Diagnostic]) {
        let (file, diagnostics) = parse(Array(source.utf8))
        // A string is UTF-8, so it always parses to a file.
        guard let file else { preconditionFailure("a string is UTF-8") }
        return (file, diagnostics)
    }

    /// Parses `bytes`, read from `file`, with the lexer's and the parser's diagnostics in source order. Bytes that
    /// aren't UTF-8 can't be read as text at all, and parse to no file.
    public static func parse(
        _ bytes: consuming [UInt8], in file: borrowing SourceFileID = .compiled,
    ) -> (file: SourceFile?, diagnostics: [Diagnostic]) {
        let (tokens, lexerErrors) = Lexer.tokenize(bytes, in: file)
        guard let tokens else { return (nil, lexerErrors) }

        var parser = Parser(consume bytes, tokens: consume tokens, lexerErrors: consume lexerErrors)
        let file = parser.parseFile()
        return (file, parser.diagnostics.inSourceOrder)
    }

    var current: Token { tokens[position] }
    var atEnd: Bool { current.kind == .eof }

    /// The range of the token before the current one.
    var previousRange: SourceRange { tokens[max(position - 1, 0)].range }

    var atStatementEnd: Bool { current.endsStatement }

    func peek(_ ahead: borrowing Int = 1) -> Token {
        tokens[min(position + ahead, tokens.count - 1)]
    }

    /// The range from the start of `start` to the end of the token before the current one.
    func range(from start: borrowing SourceRange) -> SourceRange { start.to(previousRange) }

    /// How many brackets the tokens from the one at `start` up to the current one open and leave unclosed.
    func bracketsLeftOpen(since start: borrowing Int) -> Int {
        tokens[start..<position].reduce(0) { depth, token in token.bracketDepth(from: depth) }
    }

    /// Moves past the current token, unless it ends the file, and returns it.
    @discardableResult
    mutating func advance() -> Token {
        let token = tokens[position]
        // The end of the file stays current, so every read after it finds `.eof`.
        if position < tokens.count - 1 { position += 1 }
        return token
    }

    mutating func consume(_ punct: borrowing Punct) -> Bool {
        // Any other token stays current.
        guard current.isPunct(punct) else { return false }
        advance()
        return true
    }

    mutating func consume(_ keyword: borrowing Keyword) -> Bool {
        // Any other token stays current.
        guard current.isKeyword(keyword) else { return false }
        advance()
        return true
    }

    @discardableResult
    mutating func expect(_ punct: borrowing Punct, else error: borrowing ErrorCase) throws(ParseFailure) -> Token {
        // Any other token is reported as `error`.
        guard current.isPunct(punct) else { throw fail(error) }
        return advance()
    }

    mutating func expectIdentifier(else error: borrowing ErrorCase) throws(ParseFailure) -> (String, SourceRange) {
        // Any other token is reported as `error`.
        guard case .identifier(let name) = current.kind else { throw fail(error) }
        return (name, advance().range)
    }

    /// Reports `error` at the current token, or the unexpected character the token is, and returns the failure to
    /// throw. A token the lexer reported already is reported no second time.
    mutating func fail(_ error: borrowing ErrorCase) -> ParseFailure {
        switch current.kind {
        // A malformed literal is the lexer's error, reported already, so nothing more is.
        case .invalid:
            break

        // A character outside the grammar is the error, whatever the parser expected in its place.
        case .unexpected(let character):
            report(.unexpectedCharacter(character: character))

        // Any other token is what the parser found in place of what it expected.
        default:
            report(error(found(current)))
        }
        return ParseFailure()
    }

    /// Reports `code` at the current token.
    mutating func report(_ code: consuming ErrorCode) {
        report(code, at: current.range)
    }

    /// Reports `code` at `range`.
    mutating func report(_ code: consuming ErrorCode, at range: consuming SourceRange) {
        diagnostics.append(Diagnostic(code, at: range))
    }

    /// Reports the label that comes next where it is `self`. A method's receiver is its first parameter, labeled
    /// `self`, so a label the source writes as `self` would give another function a method's name.
    mutating func reportSelfLabel() {
        if current.isKeyword(.`self`) { report(.selfLabel) }
    }

    /// What the parser found in `token`, as an error names it.
    private func found(_ token: borrowing Token) -> FoundToken {
        switch token.kind {
        case .newline: .newline
        case .eof: .endOfFile
        default: .token(token.description)
        }
    }
}
