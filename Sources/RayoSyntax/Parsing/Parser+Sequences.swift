internal import RayoDiagnostics
internal import RayoSource

/// Parses the grammar's sequences of items: statements and declarations, one to a line or `;`, and the
/// arguments, parameters and fields a `(` opens, separated by commas.
extension Parser {
    /// Parses items separated by newlines or `;`, up to a `}`, the end of the file or where `isAtEnd` says, which it
    /// leaves for the caller. An item that fails is skipped, and its error stays reported; `failed` gives what the
    /// sequence keeps in its place, from how it failed and the source it covers, or nil where it keeps nothing.
    mutating func parseLines<T, Failure: Error>(
        until isAtEnd: borrowing (inout Parser) -> Bool = { _ in false },
        ifUnended unended: borrowing ErrorCase,
        _ item: borrowing (inout Parser) throws(Failure) -> T,
        ifFailed failed: borrowing (Failure, SourceLocation) -> T?,
    ) -> [T] {
        var items: [T] = []
        skipSeparators()
        while !current.isPunct(.rbrace) && !reachedEof && !isAtEnd(&self) {
            let first = position
            let start = current.location
            do {
                items.append(try item(&self))
                // An item that runs on past its end is kept, and the rest of it reported and skipped.
                if !atStatementEnd {
                    _ = fail(unended)
                    recover()
                }
            } catch {
                // An item that failed is skipped, up to its end, and kept as `failed` says. One that lacks a `}` ends
                // before the next declaration. The item covers at least its first token, which it either read or the
                // skipping did.
                if position == first || !isAtDeclarationInOpenFunction() && !isAtDeclarationAfterOpenType() {
                    recover()
                }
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
        // Get back to the list itself.
        leaveBrackets(openedSince: start)

        // Skip to the end of the item.
        let listClosesAhead = closingParentheses[position] != nil
        recover(upTo: listClosesAhead ? [.comma, .rparen] : [.comma, .rparen, .lbrace])
    }

    /// Skips the rest of a declaration's header that failed, up to the `{` of a body. Where a `)` at this level comes
    /// first, the skip goes past it, so a `{` inside the header's list isn't taken for the body.
    mutating func skipHeader() {
        // Go past the `)`.
        if let closing = closingParentheses[position] {
            advance(past: closing)
        }

        // Go on to the body.
        recover(upTo: [.lbrace])
    }

    mutating func skipSeparators() {
        while current.kind == .newline || current.isPunct(.semicolon) {
            advance()
        }
    }

    /// Skips the rest of an item that failed, up to the newline or `;` that ends it, the `}` after it, the end of the
    /// file, or one of `stops` or `keywords`, none of them inside a bracket that opens on the way.
    mutating func recover(
        upTo stops: borrowing [Punct] = [],
        orBefore keywords: borrowing [Keyword] = [],
    ) {
        while !atStatementEnd {
            // One of the tokens to stop at ends the item.
            if stops.contains(where: current.isPunct) || keywords.contains(where: current.isKeyword) {
                return
            }
            skipTokenOrBrackets()
        }
    }

    /// Moves past the current token, and where it opens a bracket that is closed before the token at `end`, past all
    /// that the bracket holds.
    mutating func skipTokenOrBrackets(before end: borrowing Int = .max) {
        let closer = closers[position] ?? position
        advance(past: closer < end ? closer : position)
    }

    /// Moves past the end of the outermost bracket that the tokens from the one at `start` opened and that closes at
    /// the current token or after it, and before the one at `end`. One that is never closed holds nothing, so the
    /// parser is already outside it.
    mutating func leaveBrackets(openedSince start: borrowing Int, before end: borrowing Int = .max) {
        for index in start..<position {
            if let closer = closers[index], closer >= position, closer < end {
                advance(past: closer)
                return
            }
        }
    }
}
