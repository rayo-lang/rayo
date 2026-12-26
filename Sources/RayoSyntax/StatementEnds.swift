/// Where statements end: which newlines in a file's tokens end a statement, and which only break a line.
enum StatementEnds {
    /// Keeps the newlines that end a statement, and drops those that only break a line.
    static func significantNewlines(_ raw: borrowing Span<Token>) -> [Token] {
        var result: [Token] = []
        var brackets: [Punct] = []
        for index in raw.indices {
            let token = raw[index]
            switch token.kind {
            // An opening bracket becomes the innermost one, which decides what a newline inside it means.
            case .punct(let bracket) where [.lparen, .lbracket, .lbrace].contains(bracket):
                brackets.append(bracket)

            // A closing bracket ends the innermost one; a stray one ends nothing.
            case .punct(.rparen),
                .punct(.rbracket),
                .punct(.rbrace):
                _ = brackets.popLast()

            // A newline is kept where it ends a statement, and each `continue` drops it where the statement goes on.
            case .newline:
                // Where `(` or `[` is the innermost bracket, a call's arguments, a grouped expression, an array type
                // and an array literal run across lines.
                if brackets.last == .lparen || brackets.last == .lbracket {
                    continue
                }
                // A line that ends in a binary or assignment operator, `->`, `(`, `[` or `{` runs on into the next.
                if let previous = result.last, continuesLine(previous) {
                    continue
                }
                // A line that ends in `,` runs on into the next item of its list. A keyword such as `let` starts no
                // item, so a newline before one stays, and the parser reports the missing item there.
                if result.last?.isPunct(.comma) == true, index + 1 < raw.count, !raw[index + 1].startsNoItem {
                    continue
                }
                // A line that starts with `.`, `->`, `{`, `else`, `where`, or an operator that is always binary
                // joins the line above.
                if index + 1 < raw.count, joinsLine(raw[index + 1]) {
                    continue
                }
                // A blank line, or a newline before the first statement, ends nothing.
                if result.isEmpty || result.last?.kind == .newline {
                    continue
                }

            // Every other token needs no bookkeeping.
            default:
                break
            }

            // Keep every token that no test above dropped.
            result.append(consume token)
        }
        return result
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
