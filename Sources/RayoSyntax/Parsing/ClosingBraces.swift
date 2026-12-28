/// Where the blocks in a file close: for each `{`, the `}` that closes it.
struct ClosingBraces: ~Copyable {
    private var closing: [Int?]
    private var open: [Int] = []

    /// Whether a keyword after the last token is a name: a label after a `(` or a `,`, or a member after a `.`.
    private var isAtName = false
    /// Whether the header of a function or a `deinit` is being read, so the next `{` opens its body.
    private var isInHeader = false
    /// The `{` of the last function or `deinit` that has a body.
    private var body: Int?

    /// Gives, at the index of each `{`, the index of its `}`. Every other token has nil, and so has each `{` in a
    /// function that leaves a block open, since nothing says which of them isn't closed.
    static func indices(_ tokens: borrowing Span<Token>) -> [Int?] {
        // Match each brace, in source order.
        var braces = ClosingBraces(count: tokens.count)
        for index in tokens.indices {
            braces.read(tokens[index], at: index)
        }

        // What is still open at the end of the file is never closed.
        if let first = braces.open.first {
            braces.leaveOpen(first..<tokens.count)
        }
        return braces.closing
    }

    private init(count: borrowing Int) {
        closing = Array(repeating: nil, count: copy count)
    }

    private mutating func read(_ token: borrowing Token, at index: borrowing Int) {
        // Tell the next token whether it may be a name.
        let isName = isAtName
        isAtName = token.isPunct(.lparen) || token.isPunct(.comma) || token.isPunct(.dot)

        // Take in what the token opens, closes or declares.
        switch token.kind {
        // A declaration stands in no function, so a function before it that is still open is never closed.
        case .keyword(.func) where !isName,
            .keyword(.deinit) where !isName,
            .keyword(.struct) where !isName,
            .keyword(.enum) where !isName:
            if let body, closing[body] == nil {
                leaveOpen(body..<index)
            }
            body = nil
            isInHeader = token.isKeyword(.func) || token.isKeyword(.deinit)

        // The first brace after a function's header opens its body.
        case .punct(.lbrace):
            if isInHeader {
                body = copy index
                isInHeader = false
            }
            open.append(copy index)

        // A brace closes the innermost block. One that closes nothing is passed over.
        case .punct(.rbrace):
            if let opening = open.popLast() {
                closing[opening] = copy index
            }

        // A function without a body ends with its header.
        default:
            if token.endsStatement {
                isInHeader = false
            }
        }
    }

    /// Gives up on the blocks that open among `tokens`, the first of which is never closed.
    private mutating func leaveOpen(_ tokens: borrowing Range<Int>) {
        // A brace after them closes a block around them.
        while let last = open.last, last >= tokens.lowerBound {
            open.removeLast()
        }

        // Which of those inside were closed is unknown.
        for index in copy tokens {
            closing[index] = nil
        }
    }
}
