public import RayoDiagnostics
public import RayoSource

extension SourceFile {
    /// Tokenizes and parses the file, returning diagnostics from both stages in source order.
    public consuming func parse() -> (file: ParsedFile?, diagnostics: [Diagnostic]) {
        let (tokenized, lexerErrors) = tokenize()
        guard let tokenized else {
            return (nil, consume lexerErrors)
        }

        let (parsed, parserErrors) = tokenized.parse()
        let diagnostics = (lexerErrors + parserErrors).inSourceOrder
        return (consume parsed, consume diagnostics)
    }
}

extension TokenizedFile {
    /// Builds the syntax tree from the existing tokens, retaining partial declarations after errors.
    public consuming func parse() -> (file: ParsedFile, diagnostics: [Diagnostic]) {
        var parser = Parser(consume self)
        let items = parser.parseFileItemsToEnd()
        let parsed = ParsedFile(tokenizedFile: parser.file, items: consume items)
        return (consume parsed, parser.diagnostics)
    }
}

/// Reads declarations and expressions from one tokenized file.
struct Parser: ~Copyable {
    /// Builds a syntax error from the token the parser found.
    typealias ErrorCase = (FoundToken) -> ErrorCode

    let file: TokenizedFile
    private(set) var position = 0

    var nesting = NestingDepth()

    /// The index of the bracket that closes each opening one, or nil where none does. Found once, when an error first
    /// needs one.
    private(set) lazy var closers = BracketPairs.closers(file.tokens.span)

    /// The index of the `)` that closes the list each token is in, or nil where the declaration ends first. Found once,
    /// when an error first needs one.
    private(set) lazy var closingParentheses = {
        let closers = closers
        return ClosingParentheses.indices(file.tokens.span, closers: closers.span)
    }()

    /// Where the blocks end, and which braces are missing or one too many. Found once, when an error first needs them.
    lazy var blockEnds = {
        let closers = closers
        return BlockEnds(file.tokens.span, closers: closers.span)
    }()

    /// Whether a brace is known to be missing or one too many. Asked before `blockEnds`, which takes longer to find.
    var hasMisplacedBrace: Bool {
        mutating get { foundOpenFunction ? true : hasUnpairedBrace }
    }

    /// Whether some function so far was found to lack its `}`. A later `}` is one too many where each brace has a pair.
    var foundOpenFunction = false

    /// Whether some `{` has no `}`, or some `}` no `{` before it. Found once, at the file's first `when` or type body.
    private lazy var hasUnpairedBrace = {
        let tokens = file.tokens.span
        var depth = 0
        for index in tokens.indices where depth >= 0 {
            depth += tokens[index].isPunct(.lbrace) ? 1 : tokens[index].isPunct(.rbrace) ? -1 : 0
        }
        return depth != 0
    }()

    /// The last search for the first item in a `static if`, from the outermost `static` to that item.
    var searchedStaticIfs = 0..<0

    /// The index of the first arm of the last `when` found to lack its `{`. The subject before it ends there.
    var armsWithoutBrace: Int?

    fileprivate var diagnostics: [Diagnostic] = []

    fileprivate init(_ file: consuming TokenizedFile) {
        self.file = consume file
    }

    var current: Token { file.tokens[position] }
    var reachedEof: Bool { current.kind == .eof }

    var previousTokenLocation: SourceLocation {
        precondition(position > 0, "The parser must consume a token before reading its location")
        return file.tokens[position - 1].location
    }

    var atStatementEnd: Bool { current.endsStatement }

    func peek(_ ahead: borrowing Int = 1) -> Token {
        file.tokens[min(position + ahead, file.tokens.count - 1)]
    }

    /// Covers the parsed construct from its first token through the last token consumed.
    func location(from start: borrowing SourceLocation) -> SourceLocation {
        start.to(previousTokenLocation)
    }

    /// Moves past the current token, unless it ends the file, and returns it.
    @discardableResult
    mutating func advance() -> Token {
        let token = current
        if position < file.tokens.count - 1 {
            position += 1
        }
        return token
    }

    /// Moves past the tokens up to the one at `last`, and past that one.
    mutating func advance(past last: borrowing Int) {
        while position <= last {
            advance()
        }
    }

    mutating func consume(_ punct: borrowing Punct) -> Bool {
        // Any other token stays current.
        guard current.isPunct(punct) else {
            return false
        }
        advance()
        return true
    }

    mutating func consume(_ keyword: borrowing Keyword) -> Bool {
        // Any other token stays current.
        guard current.isKeyword(keyword) else {
            return false
        }
        advance()
        return true
    }

    @discardableResult
    mutating func expect(_ punct: borrowing Punct, else error: borrowing ErrorCase) throws(ParseFailure) -> Token {
        // Any other token is reported as `error`.
        guard current.isPunct(punct) else {
            throw fail(error)
        }
        return advance()
    }

    mutating func expect(_ keyword: borrowing Keyword, else error: borrowing ErrorCase) throws(ParseFailure) {
        // Any other token is reported as `error`.
        guard consume(keyword) else {
            throw fail(error)
        }
    }

    mutating func expectIdentifier(else error: borrowing ErrorCase) throws(ParseFailure) -> Identifier {
        guard case .identifier(let name) = current.kind else {
            throw fail(error)
        }

        return Identifier(text: name, location: advance().location)
    }

    /// Records a syntax error and returns the failure that starts parser recovery.
    mutating func fail(_ error: borrowing ErrorCase) -> ParseFailure {
        switch current.kind {
        case .invalid:
            // The lexer already reported this error.
            break
        case .unexpected(let character):
            reportError(.unexpectedCharacter(character: SourceCharacter(character)))
        case .newline:
            reportError(error(.newline))
        case .eof:
            reportError(error(.endOfFile))
        case .identifier,
            .keyword,
            .intLiteral,
            .floatLiteral,
            .punct:
            let spelling = file.source.text(at: current.location)
            reportError(error(.token(consume spelling)))
        }

        return ParseFailure()
    }

    /// Uses the current token's location when the caller omits one.
    mutating func reportError(_ code: consuming ErrorCode, at location: consuming SourceLocation? = nil) {
        let diagnostic = Diagnostic(consume code, at: location ?? current.location)
        diagnostics.append(consume diagnostic)
    }
}
