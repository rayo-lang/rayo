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
        // How many brackets are around the declaration whose header is being read, or nil outside any header.
        var headerDepth: Int?
        for index in raw.indices {
            let token = raw[index]

            // A header begins with the declaration's keyword, and ends with a line.
            if token.isKeyword(.case) || raw.beginsDeclaration(at: index) {
                headerDepth = open.count
            }

            // The innermost bracket decides what a newline inside it means. One that is never closed holds nothing.
            if let closer = closers[index] {
                open.append(OpenBracket(holdsList: !token.isPunct(.lbrace), closer: closer))
            } else if index == open.last?.closer {
                open.removeLast()
            }

            // Keep every token but the newlines that end nothing.
            guard token.kind == .newline else {
                result.append(consume token)
                continue
            }
            let isInList = open.last?.holdsList ?? false
            let isInHeader = headerDepth == open.count
            if !isInList, endsStatement(at: index, in: raw, after: result.last, isInHeader: isInHeader) {
                result.append(consume token)
                headerDepth = nil
            }
        }
        return result
    }

    /// Whether the newline at `index`, outside any list that is closed, ends a statement. `previous` is the last token
    /// kept before it, and `isInHeader` says whether both are in the header of a declaration.
    private static func endsStatement(
        at index: borrowing Int,
        in raw: borrowing Span<Token>,
        after previous: borrowing Token?,
        isInHeader: borrowing Bool,
    ) -> Bool {
        // A blank line, or a newline before the first statement, ends nothing.
        guard let previous = copy previous, previous.kind != .newline else {
            return false
        }

        // A line that ends in `(`, `[` or `{` runs on into the next.
        if [.lparen, .lbracket, .lbrace].contains(where: { [previous] in previous.isPunct($0) }) {
            return false
        }

        // So does one that ends in a binary or assignment operator or `->`, unless the next starts a declaration,
        // which is never the rest of a line. The newline then stays, and the parser reports what is missing there.
        if lacksRest(previous), !raw.startsDeclaration(at: index + 1) {
            return false
        }

        // The newline that ends the file ends its last statement too.
        guard index + 1 < raw.count else {
            return true
        }
        let next = raw[index + 1]

        // A line that ends in `,` runs on into the next item of its list. A keyword such as `for` starts no item, so a
        // newline before one stays, and the parser reports the missing item there.
        if previous.isPunct(.comma), startsItem(at: index + 1, in: raw, isInHeader: isInHeader) {
            return false
        }

        // A line that starts with `.`, `->`, `{`, `else`, `where`, or an operator that is always binary joins the line
        // above.
        return !joinsLine(next)
    }

    /// Whether the token at `index`, after a `,`, can start another item of a list. `isInHeader` says whether the list
    /// is in the header of a declaration, so it may hold fields or parameters.
    private static func startsItem(
        at index: borrowing Int,
        in raw: borrowing Span<Token>,
        isInHeader: borrowing Bool,
    ) -> Bool {
        // Any token but a keyword can, and so can a keyword that starts an expression.
        guard case .keyword(let keyword) = raw[index].kind, !keyword.startsExpression else {
            return true
        }

        // Any keyword can be a label, right before a `:`.
        if index + 1 < raw.count, raw[index + 1].isPunct(.colon) {
            return true
        }

        // Outside a header, a `let` begins the next statement. In one, a type begins another declaration, though a `:`
        // may follow its name.
        guard copy isInHeader, !keyword.beginsDeclaration else {
            return false
        }

        // A field starts with its `var` or `let`, and a parameter may have a label before its name.
        if keyword == .var || keyword == .let {
            return true
        }
        return index + 2 < raw.count ? raw[index + 2].isPunct(.colon) : false
    }

    /// Whether a line that ends in `token`, an operator or `->`, lacks the operand or the type that comes after it.
    private static func lacksRest(_ token: borrowing Token) -> Bool {
        // Operators and `->` are punctuation.
        guard case .punct(let punct) = token.kind else {
            return false
        }
        let isOperator = punct.binaryOperator != nil || punct.rangeOperator != nil || punct.assignOperator != nil
        return isOperator || punct == .arrow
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
