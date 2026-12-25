internal import RayoDiagnostics
internal import RayoSource

/// Parses the grammar's sequences of items: statements and declarations, one to a line or `;`, and the
/// arguments, parameters and fields a `(` opens, separated by commas.
extension Parser {
    /// Parses items separated by newlines or `;`, up to a `}` or the end of the file, which it leaves for the
    /// caller. An item that fails is skipped, and its error stays reported; `failed` gives what the sequence keeps in
    /// its place, from how it failed and the source it covers, or nil where it keeps nothing.
    mutating func parseLines<T, Failure: Error>(
        ifUnended unended: borrowing ErrorCase,
        _ item: borrowing (inout Parser) throws(Failure) -> T,
        ifFailed failed: borrowing (Failure, SourceLocation) -> T?,
    ) -> [T] {
        var items: [T] = []
        skipSeparators()
        while !current.isPunct(.rbrace) && !reachedEof {
            let start = current.location
            do {
                items.append(try item(&self))
                // An item that runs on past its end is kept, and the rest of it reported and skipped.
                if !atStatementEnd {
                    _ = fail(unended)
                    recover()
                }
            } catch {
                // An item that failed is skipped, up to its end, and kept as `failed` says. The item covers at least
                // its first token, which it either read or the skipping did.
                recover()
                if let kept = failed(error, location(from: start)) {
                    items.append(consume kept)
                }
            }
            skipSeparators()
        }
        return items
    }

    /// After an opening bracket: parses items separated by commas, with an optional trailing comma, and `closing`, the
    /// bracket that closes it.
    mutating func parseList<T>(
        upTo closing: borrowing Punct,
        ifUnclosed unclosed: borrowing ErrorCase,
        _ item: borrowing (inout Parser) throws(ParseFailure) -> T,
    ) throws(ParseFailure) -> [T] {
        // Read each item, up to the one without a comma after it.
        var items: [T] = []
        while !current.isPunct(closing) {
            items.append(try item(&self))
            if !consume(.comma) {
                break
            }
        }

        // The list ends with its closing bracket.
        try expect(closing, else: unclosed)
        return items
    }

    /// Reads function parameters or struct fields through the closing `)`, and gives nil where any of them failed. It
    /// goes on past an item that failed, so each one's errors are reported.
    mutating func parseParametersOrFields<T>(
        ifUnclosed unclosed: borrowing ErrorCase,
        _ item: borrowing (inout Parser) throws(ParseFailure) -> T,
    ) throws(ParseFailure) -> [T]? {
        // Read each item up to the closing parenthesis.
        var items: [T] = []
        var hasFailed = false
        while !current.isPunct(.rparen) {
            // Read the item, or skip it where it fails and more of the list follows.
            let start = position
            do {
                items.append(try item(&self))
            } catch {
                skipFailedItem(openedSince: start)
                hasFailed = true
                guard current.isPunct(.comma) || current.isPunct(.rparen) else {
                    throw error
                }
            }

            // An item without a comma after it is the last.
            if !consume(.comma) {
                break
            }
        }

        // The list ends with its closing parenthesis.
        try expect(.rparen, else: unclosed)
        return hasFailed ? nil : items
    }

    /// Skips a malformed parameter or field up to the next comma or closing parenthesis.
    /// If the closing parenthesis is missing, the opening brace can start the declaration's body.
    private mutating func skipFailedItem(openedSince start: borrowing Int) {
        let open = bracketsLeftOpen(since: start)
        let listClosesAhead = closingParenthesisAhead(insideBrackets: open) != nil
        let stops: [Punct] = listClosesAhead ? [.comma, .rparen] : [.comma, .rparen, .lbrace]
        recover(upTo: stops, insideBrackets: open)
    }

    /// Skips the rest of a declaration's header that failed, up to the `{` of a body. Where a `)` at this level comes
    /// first, the skip goes past it, so a `{` inside the header's list isn't taken for the body.
    mutating func skipHeader() {
        if let ahead = closingParenthesisAhead() {
            for _ in 0...ahead {
                advance()
            }
        }
        recover(upTo: [.lbrace])
    }

    mutating func skipSeparators() {
        while current.kind == .newline || current.isPunct(.semicolon) {
            advance()
        }
    }

    /// How many tokens past the current one the `)` at its level comes, or nil where the declaration ends first. `open`
    /// counts the brackets the current token is inside, which close before that level.
    func closingParenthesisAhead(insideBrackets open: consuming Int = 0) -> Int? {
        var depth = open
        var ahead = 0
        while true {
            // The file may end before any `)`.
            let token = peek(ahead)
            if token.kind == .eof {
                return nil
            }

            // At the parser's level, a `)` closes the bracket it is in, unless the declaration ends first.
            if depth == 0, token.isPunct(.rparen) {
                return ahead
            }
            if depth == 0, token.endsStatement {
                return nil
            }

            // Every other token is passed over.
            depth = token.bracketDepth(from: depth)
            ahead += 1
        }
    }

    /// Skips the rest of an item that failed, up to the newline or `;` that ends it, the `}` after it, the end of the
    /// file, or one of `stops` or `keywords` outside the item's brackets. `open` counts those it opened before it
    /// failed.
    mutating func recover(
        upTo stops: borrowing [Punct] = [],
        orBefore keywords: borrowing [Keyword] = [],
        insideBrackets open: consuming Int = 0,
    ) {
        var depth = open
        while !reachedEof {
            // Outside the item's brackets, the end of its statement or one of the tokens to stop at ends it.
            let isAtStop = stops.contains(where: current.isPunct) || keywords.contains(where: current.isKeyword)
            if depth == 0, atStatementEnd || isAtStop {
                return
            }

            // Every other token is skipped, a bracket with all it holds, and a stray closer on its own.
            depth = current.bracketDepth(from: depth)
            advance()
        }
    }
}
