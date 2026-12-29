/// How the brackets among a file's tokens pair up. A closing bracket closes one of its own kind, so one that is missing
/// leaves the brackets around it as they are.
struct BracketPairs: ~Copyable {
    private var closers: [Int?]

    /// The brackets of each kind that are still open, innermost last.
    private var parentheses: [Int] = []
    private var squareBrackets: [Int] = []
    private var braces: [Int] = []

    /// Gives, at the index of each opening bracket, the index of the one that closes it, or nil where none does. Every
    /// other token has nil too. The tokens may hold every newline, or only those that end a statement.
    static func closers(_ tokens: borrowing Span<Token>) -> [Int?] {
        var pairs = BracketPairs(count: tokens.count)
        for index in tokens.indices {
            if case .punct(let punct) = tokens[index].kind {
                pairs.read(punct, at: index)
            } else if tokens.beginsDeclaration(at: index) {
                // A declaration stands in no list, so one before it in its block that is still open is never closed.
                pairs.leaveListsOpen()
            }
        }
        return pairs.closers
    }

    private init(count: borrowing Int) {
        closers = Array(repeating: nil, count: copy count)
    }

    /// Takes in the bracket that `punct` opens or closes, where it is one.
    private mutating func read(_ punct: borrowing Punct, at index: borrowing Int) {
        switch punct {
        case .lparen:
            parentheses.append(copy index)
        case .lbracket:
            squareBrackets.append(copy index)
        case .lbrace:
            braces.append(copy index)

        // A `)` or a `]` closes a bracket of its kind in the innermost block, and no bracket around that block.
        case .rparen:
            if let opening = parentheses.last, opening > braces.last ?? -1 {
                close(opening, at: index)
            }
        case .rbracket:
            if let opening = squareBrackets.last, opening > braces.last ?? -1 {
                close(opening, at: index)
            }

        // A `}` closes the innermost block.
        case .rbrace:
            if let opening = braces.last {
                close(opening, at: index)
            }

        // Any other punctuation is no bracket.
        default:
            break
        }
    }

    /// Pairs the bracket at `opening` with the one at `index`. The brackets that opened after it are never closed.
    private mutating func close(_ opening: borrowing Int, at index: borrowing Int) {
        closers[copy opening] = copy index
        Self.drop(&parentheses, from: opening)
        Self.drop(&squareBrackets, from: opening)
        Self.drop(&braces, from: opening)
    }

    /// Gives up on the lists that opened in the innermost block. A list around the block may still be closed after it.
    private mutating func leaveListsOpen() {
        let block = braces.last ?? 0
        Self.drop(&parentheses, from: block)
        Self.drop(&squareBrackets, from: block)
    }

    /// Removes the brackets of `open` that stand at `opening` or after it.
    private static func drop(_ open: inout [Int], from opening: borrowing Int) {
        while let last = open.last, last >= opening {
            open.removeLast()
        }
    }
}

extension Span<Token> {
    /// Whether each `{` has a `}` after it, and each `}` a `{` before it.
    var hasPairedBraces: Bool {
        var depth = 0
        for index in indices {
            if self[index].isPunct(.lbrace) {
                depth += 1
            } else if self[index].isPunct(.rbrace) {
                depth -= 1
            }

            // A `}` that closes nothing has no pair, whatever comes after it.
            if depth < 0 {
                return false
            }
        }
        return depth == 0
    }
}
