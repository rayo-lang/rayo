/// How the brackets among a file's tokens pair up. A closing bracket closes one of its own kind, so one that is missing
/// leaves the brackets around it as they are.
struct BracketPairs: ~Copyable {
    private var closers: [Int?]

    /// The brackets of each kind that are still open, innermost last.
    private var parentheses: [Int] = []
    private var squareBrackets: [Int] = []
    private var braces: [Int] = []

    /// Whether a keyword after the tokens read so far is a name.
    private var isAtName = false

    /// Gives, at the index of each opening bracket, the index of the one that closes it, or nil where none does. Every
    /// other token has nil too. The tokens may hold every newline, or only those that end a statement.
    static func closers(_ tokens: borrowing Span<Token>) -> [Int?] {
        var pairs = BracketPairs(count: tokens.count)
        for index in tokens.indices {
            pairs.read(tokens[index], at: index)
        }
        return pairs.closers
    }

    private init(count: borrowing Int) {
        closers = Array(repeating: nil, count: copy count)
    }

    private mutating func read(_ token: borrowing Token, at index: borrowing Int) {
        switch token.kind {
        case .punct(let punct):
            read(punct, at: index)
            isAtName = punct.precedesName

        // A declaration stands in no list, so one before it that is still open is never closed.
        case .keyword(let keyword):
            if keyword.declaresFunctionOrType, !isAtName {
                leaveListsOpen()
            }
            isAtName = false

        // A name may stand on the line after its `(` or `,`.
        case .newline:
            break

        // Every other token is no bracket, and no name follows it.
        default:
            isAtName = false
        }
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

        // A `}` closes the innermost block. One that closes nothing still ends the lists before it.
        case .rbrace:
            if let opening = braces.last {
                close(opening, at: index)
            } else {
                leaveListsOpen()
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

    private mutating func leaveListsOpen() {
        parentheses.removeAll(keepingCapacity: true)
        squareBrackets.removeAll(keepingCapacity: true)
    }

    /// Removes the brackets of `open` that stand at `opening` or after it.
    private static func drop(_ open: inout [Int], from opening: borrowing Int) {
        while let last = open.last, last >= opening {
            open.removeLast()
        }
    }
}
