/// What comes after each token of a file. It is found in one pass, so looking ahead from many tokens walks none twice.
/// Each array holds an answer at each token's index.
struct LookAhead {
    /// The index of the first `{` or end of a statement from the token on.
    private(set) var openingOrEnd: [Int]

    /// The index of the first token from the token on that is neither a newline nor a `;`.
    private(set) var item: [Int]

    /// Whether an arm of a `when` reads from the token on: its patterns or `else`, then the `{` of its body, before the
    /// statement ends. No arm holds a declaration, nor an `if` or another expression with a block of its own.
    private(set) var isArm: [Bool]

    /// The index of the last line from the token on to start as an arm of a `when` that starts no statement, up to the
    /// first `{` or end of a statement. Nothing counts inside a bracket that opens on the way, nor after one that
    /// closes, nor after an `if` or another word that the next `{` belongs to.
    private(set) var arm: [Int?]

    /// Whether the token is the keyword of a declaration that begins there, or begins a `static if` of declarations.
    private(set) var beginsDeclarations: [Bool]

    /// Whether a `}` ends the block that the token is in before any declaration begins.
    private(set) var endsBeforeDeclaration: [Bool]

    /// Looks through `tokens`, which end with the end-of-file marker. `closers` holds what closes each opening bracket.
    init(_ tokens: borrowing Span<Token>, closers: borrowing Span<Int?>) {
        openingOrEnd = Array(tokens.indices)
        item = openingOrEnd
        arm = Array(repeating: nil, count: tokens.count)
        isArm = Array(repeating: false, count: tokens.count)
        beginsDeclarations = isArm
        endsBeforeDeclaration = isArm

        // Go backwards, so the answers for the tokens after each one are already known.
        for index in tokens.indices.dropLast().reversed() {
            // Find where the line goes, and which declaration the token begins.
            let token = tokens[index]
            if !token.endsStatement, !token.isPunct(.lbrace) {
                openingOrEnd[index] = openingOrEnd[index + 1]
                arm[index] = tokens.startsArm(at: index) ? arm[index + 1] ?? index : arm[index + 1]
            } else if token.kind == .newline || token.isPunct(.semicolon) {
                item[index] = item[index + 1]
            }
            let branch = item[min(openingOrEnd[index] + 1, tokens.count - 1)]
            beginsDeclarations[index] = tokens.startsStaticIf(at: index)
                ? startsItem(at: branch, in: tokens)
                : tokens.beginsDeclaration(at: index)

            // Pass over a bracket that is closed with all it holds. Any other list bracket cuts off the arms after it.
            if let closer = closers[index] {
                arm[index] = token.isPunct(.lbrace) ? nil : arm[closer + 1]
                endsBeforeDeclaration[index] = endsBeforeDeclaration[closer + 1]
            } else {
                arm[index] = token.isListBracket ? nil : arm[index]
                endsBeforeDeclaration[index] = token.isPunct(.rbrace)
                    || !beginsDeclarations[index] && endsBeforeDeclaration[index + 1]
            }

            // Tell an arm by the `{` that ends its line, unless that belongs to something else in it.
            let hasOwnBlock = tokens.hasOwnBlock(at: index)
            arm[index] = hasOwnBlock ? nil : arm[index]
            let isInArm = !hasOwnBlock && !beginsDeclarations[index] && !token.endsStatement && !token.isPunct(.lbrace)
            if isInArm, closers[index] != nil || !token.isListBracket {
                let next = (closers[index] ?? index) + 1
                isArm[index] = tokens[next].isPunct(.lbrace) || isArm[next]
            }
        }
    }

    /// Whether the token at `index` of `tokens` starts a declaration, an enum's cases, or a `static if` of either.
    func startsItem(at index: borrowing Int, in tokens: borrowing Span<Token>) -> Bool {
        tokens.startsStaticIf(at: index) ? beginsDeclarations[index] : tokens[index].startsItem
    }
}

extension Span<Token> {
    /// Whether the token at `index` starts a line, and an arm of a `when` in it. A line after a `,` goes on with the
    /// patterns of the arm above.
    fileprivate func startsArm(at index: borrowing Int) -> Bool {
        guard index > 0, self[index].startsArm, !self[index - 1].isPunct(.comma) else {
            return false
        }
        return self[index - 1].location.end.line < self[index].location.start.line
    }

    /// Whether the next `{` after the token at `index` opens a block of its own, as after an `if`. An `unsafe` may take
    /// an expression in place of a block, and a word after a `.` is a name.
    fileprivate func hasOwnBlock(at index: borrowing Int) -> Bool {
        let previous = self[Swift.max(index - 1, 0)]
        guard case .keyword(let keyword) = self[index].kind, !previous.isPunct(.dot) else {
            return false
        }
        return switch keyword {
        case .if,
            .when,
            .while,
            .for:
            true
        case .unsafe:
            self[index + 1].isPunct(.lbrace)
        default:
            false
        }
    }
}

extension Token {
    /// Whether the token can start an arm of a `when` and no statement: the `.` of a case, or an `else`.
    var startsArm: Bool { isPunct(.dot) || isKeyword(.else) }

    /// Whether an expression can end with the token.
    var endsExpression: Bool {
        switch kind {
        case .identifier,
            .intLiteral,
            .floatLiteral,
            .punct(.rparen),
            .punct(.rbracket),
            .keyword(.true),
            .keyword(.false),
            .keyword(.`self`),
            .keyword(.Self):
            true
        default:
            false
        }
    }

    /// Whether the token is a word or a number that can start a statement, and so goes on from no expression before it.
    var startsStatement: Bool {
        switch kind {
        case .identifier,
            .intLiteral,
            .floatLiteral,
            .keyword(.let),
            .keyword(.var),
            .keyword(.ref),
            .keyword(.return),
            .keyword(.break),
            .keyword(.continue),
            .keyword(.while),
            .keyword(.for),
            .keyword(.static):
            true
        case .keyword(let keyword):
            keyword.startsExpression
        default:
            false
        }
    }

    /// Whether the token is a `(`, `)`, `[` or `]`.
    fileprivate var isListBracket: Bool {
        isPunct(.lparen) || isPunct(.rparen) || isPunct(.lbracket) || isPunct(.rbracket)
    }
}
