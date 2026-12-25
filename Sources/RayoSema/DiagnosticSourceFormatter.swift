import RayoSource
import RayoSyntax

/// Formats a section of a source file as a single line for a diagnostic.
struct DiagnosticSourceFormatter: ~Copyable {
    let file: TokenizedFile

    /// Keeps the original token spellings and omits comments and enclosing parentheses.
    func format(_ location: borrowing SourceLocation) -> String {
        let tokens = file.tokens(in: location)
        let content = Self.removingOuterParentheses(from: consume tokens)

        // Replace statement boundaries with semicolons and normalize gaps between tokens.
        var text = ""
        var previous: Token?
        var endsStatement = false
        for token in content {
            if token.kind == .newline {
                endsStatement = true
                continue
            }

            if let previous {
                if endsStatement, !previous.isPunct(.semicolon), !token.isPunct(.rbrace) {
                    text.append(";")
                }
                if Self.isSpaced(previous, token) {
                    text.append(" ")
                }
            }

            text += file.source.text(at: token.location)
            previous = token
            endsStatement = false
        }
        return consume text
    }

    /// Removes only pairs that enclose the entire selection, keeping both operands grouped in `(a) + (b)`.
    private static func removingOuterParentheses(from tokens: consuming ArraySlice<Token>) -> ArraySlice<Token> {
        // Count the pairs that could enclose the selection.
        var inner = copy tokens
        while inner.first?.isPunct(.lparen) == true, inner.last?.isPunct(.rparen) == true {
            inner = inner.dropFirst().dropLast()
        }
        let pairs = inner.startIndex - tokens.startIndex
        guard pairs > 0 else {
            return tokens
        }

        // A closing parenthesis inside the selection can end a candidate pair early.
        var depth = pairs
        var enclosing = pairs
        for token in inner {
            if token.isPunct(.lparen) {
                depth += 1
            } else if token.isPunct(.rparen) {
                depth -= 1
                enclosing = min(enclosing, depth)
            }
        }
        guard depth == pairs, enclosing > 0 else {
            return tokens
        }
        return tokens.dropFirst(enclosing).dropLast(enclosing)
    }

    /// Whether to keep a space between two tokens when formatting them on one line.
    private static func isSpaced(_ previous: borrowing Token, _ next: borrowing Token) -> Bool {
        let hasGap = previous.location.end.offset < next.location.start.offset
        let opensBracket = previous.isPunct(.lparen) || previous.isPunct(.lbracket)
        let closesBracket = next.isPunct(.rparen) || next.isPunct(.rbracket)
        let separates = next.isPunct(.comma) || next.isPunct(.semicolon)
        return hasGap && !opensBracket && !closesBracket && !separates && !startsMemberLine(previous, next)
    }

    /// Detects a member access that continues on the next line so its dot stays attached to the preceding value.
    private static func startsMemberLine(_ previous: borrowing Token, _ next: borrowing Token) -> Bool {
        guard next.isPunct(.dot), previous.location.end.line < next.location.start.line else {
            return false
        }

        return switch previous.kind {
        case .identifier,
            .intLiteral,
            .floatLiteral,
            .keyword(.self),
            .keyword(.true),
            .keyword(.false),
            .punct(.rparen),
            .punct(.rbracket):
            true
        default:
            false
        }
    }
}
