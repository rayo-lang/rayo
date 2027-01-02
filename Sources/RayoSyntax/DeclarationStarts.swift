/// Where declarations begin among a file's tokens. The answers are the same whether the tokens hold every newline or
/// only those that end a statement.
extension Span<Token> {
    /// Whether the token at `index`, the first of its line, starts a declaration, an enum's `case` or a `static if`. A
    /// declaration starts with its modifiers, those that the parser doesn't read yet included, or its keyword.
    func startsDeclaration(at index: borrowing Int) -> Bool {
        // The keyword comes after the modifiers.
        let keyword = indexAfterWords(from: index) { $0.isModifier }
        guard keyword < count else {
            return false
        }
        let followsStatic = keyword > 0 && self[keyword - 1].isKeyword(.static)
        return self[keyword].isDeclarationKeyword || self[keyword].isKeyword(.case)
            || followsStatic && self[keyword].isKeyword(.if)
    }

    /// The index of the first token after the run of those that `isWord` accepts, which starts at `index`. An `extern`
    /// among them has its language in parentheses after it. Where the run reaches the last token, the index is past it.
    func indexAfterWords(from index: borrowing Int, where isWord: borrowing (Token) -> Bool) -> Int {
        var next = copy index
        while next < count, isWord(self[next]) {
            let hasLanguage = self[next].isKeyword(.extern) && next + 1 < count && self[next + 1].isPunct(.lparen)
            next += hasLanguage ? 4 : 1
        }
        return next
    }

    /// Whether the token at `index` is the keyword of a function, an initializer, a `deinit`, a type or an extension
    /// that begins there. Anywhere else, the keyword stands for a name: a label after a `(` or a `,`, a member after a
    /// `.`, or a mistaken name after a `[` or in the middle of a line.
    func beginsDeclaration(at index: borrowing Int) -> Bool {
        // Any other token begins none.
        guard case .keyword(let keyword) = self[index].kind, keyword.beginsDeclaration else {
            return false
        }

        // Look at what comes before the declaration, which starts with its modifiers.
        let start = declarationStart(at: index)
        guard let previous = lastToken(before: start) else {
            return true
        }

        // A declaration may start a block, or follow a `}` or a `;`.
        if case .punct(let punct) = self[previous].kind {
            if punct.precedesName {
                return false
            }
            if [.lbrace, .rbrace, .semicolon].contains(punct) {
                return true
            }
        }

        // Any other starts a line, or follows a word that is no modifier. After a `[` or such a word, a name after the
        // keyword shows that the keyword is no name itself.
        let startsLine = self[previous].location.end.line < self[start].location.start.line
        return switch self[previous].kind {
        case .punct(.lbracket) where startsLine,
            .identifier where !startsLine:
            isBeforeName(at: index)
        case .keyword(let word) where !startsLine && word.isUnreadModifier:
            isBeforeName(at: index)
        default:
            startsLine
        }
    }

    /// Whether a name follows the token at `index` in its line.
    private func isBeforeName(at index: borrowing Int) -> Bool {
        guard index + 1 < count, case .identifier = self[index + 1].kind else {
            return false
        }
        return self[index].location.end.line == self[index + 1].location.start.line
    }

    /// The index of the first token of the declaration whose keyword is at `index`: the first of its modifiers, or the
    /// keyword itself.
    func declarationStart(at index: borrowing Int) -> Int {
        var start = copy index
        while start > 0 {
            if self[start - 1].functionModifier != nil {
                start -= 1
            } else if start > 3, self[start - 1].isPunct(.rparen), self[start - 4].isKeyword(.extern) {
                // An `extern` has its language in parentheses after it.
                start -= 4
            } else {
                break
            }
        }
        return start
    }

    /// The index of the last token before the one at `index` that is no newline, or nil where none is.
    private func lastToken(before index: borrowing Int) -> Int? {
        var previous = index - 1
        while previous >= 0, self[previous].kind == .newline {
            previous -= 1
        }
        return previous < 0 ? nil : previous
    }
}

extension Token {
    /// Whether the token is the keyword of a function, an initializer, a `deinit`, a type or an extension.
    var isDeclarationKeyword: Bool {
        guard case .keyword(let keyword) = kind else {
            return false
        }
        return keyword.beginsDeclaration
    }

    /// Whether the token is a modifier of declarations, one that the parser doesn't read yet included.
    var isModifier: Bool {
        guard case .keyword(let keyword) = kind else {
            return false
        }
        return functionModifier != nil || keyword.isUnreadModifier
    }

    /// The modifier of a function that the token is, if it is one.
    var functionModifier: FuncModifier.Kind? {
        guard case .keyword(let keyword) = kind else {
            return nil
        }
        return switch keyword {
        case .extern:
            .extern
        case .static:
            .static
        case .mutating:
            .mutating
        case .consuming:
            .consuming
        default:
            nil
        }
    }
}
