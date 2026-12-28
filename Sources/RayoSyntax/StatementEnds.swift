/// Where statements end: which newlines in a file's tokens end a statement, and which only break a line.
enum StatementEnds {
    /// A `(`, `[` or `{` that is closed further on.
    private struct OpenBracket {
        /// Whether a `(` or a `[` opened it: a call's arguments, a grouped expression, an array type or an array
        /// literal, each of which runs across lines.
        let holdsList: Bool
        /// The index of the bracket that closes it.
        let closer: Int
    }

    /// Keeps the newlines that end a statement, and drops those that only break a line.
    static func significantNewlines(_ raw: borrowing Span<Token>) -> [Token] {
        let closers = BracketPairs.closers(raw)
        var result: [Token] = []
        var open: [OpenBracket] = []
        for index in raw.indices {
            let token = raw[index]

            // The innermost bracket decides what a newline inside it means. One that is never closed holds nothing.
            if let closer = closers[index] {
                open.append(OpenBracket(holdsList: !token.isPunct(.lbrace), closer: closer))
            } else if index == open.last?.closer {
                open.removeLast()
            }

            // Keep every token but the newlines that end nothing.
            let isInList = open.last?.holdsList ?? false
            if token.kind != .newline || !isInList && endsStatement(at: index, in: raw, after: result.last) {
                result.append(consume token)
            }
        }
        return result
    }

    /// Whether the newline at `index`, outside any list, ends a statement. `previous` is the last token kept before it.
    private static func endsStatement(
        at index: borrowing Int,
        in raw: borrowing Span<Token>,
        after previous: borrowing Token?,
    ) -> Bool {
        // A blank line, or a newline before the first statement, ends nothing.
        guard let previous = copy previous, previous.kind != .newline else {
            return false
        }

        // A line that ends in a binary or assignment operator, `->`, `(`, `[` or `{` runs on into the next.
        if continuesLine(previous) {
            return false
        }

        // The newline that ends the file ends its last statement too.
        guard index + 1 < raw.count else {
            return true
        }
        let next = raw[index + 1]

        // A line that ends in `,` runs on into the next item of its list. A keyword such as `let` starts no item, so a
        // newline before one stays, and the parser reports the missing item there.
        if previous.isPunct(.comma), !next.startsNoItem {
            return false
        }

        // A line that starts with `.`, `->`, `{`, `else`, `where`, or an operator that is always binary joins the line
        // above.
        return !joinsLine(next)
    }

    /// Whether a line that ends in `token` runs on into the next line.
    private static func continuesLine(_ token: borrowing Token) -> Bool {
        // No token but punctuation runs a line on.
        guard case .punct(let punct) = token.kind else {
            return false
        }
        let isArrowOrOpeningBracket = [.arrow, .lparen, .lbracket, .lbrace].contains(punct)
        let isOperator = punct.binaryOperator != nil || punct.rangeOperator != nil || punct.assignOperator != nil
        return isOperator || isArrowOrOpeningBracket
    }

    /// Whether a line that starts with `token` joins the line above.
    private static func joinsLine(_ token: borrowing Token) -> Bool {
        switch token.kind {
        // A `-` can start a negation, and a range operator a range with no lower bound, so each begins a statement.
        case .punct(.minus),
            .punct(.halfOpenRange),
            .punct(.closedRange):
            false

        // A `.`, any other binary operator, `->` or `{` can't begin a statement, so it joins the line above. Other
        // punctuation, such as `(` or `!`, can begin one.
        case .punct(let punct):
            punct.binaryOperator != nil || [.dot, .arrow, .lbrace].contains(punct)

        // An `else` goes on from the `if` above it, and a `where` from the subject or the pattern above it.
        case .keyword(.else),
            .keyword(.where):
            true

        // Any other token begins a statement.
        default:
            false
        }
    }
}
