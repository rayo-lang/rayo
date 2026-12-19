public import RayoSource

/// A parsed file: its top-level items, and the source and tokens they were parsed from.
public struct SourceFile: Sendable {
    /// Even an empty file has an end-of-file token with its source ID.
    public var id: SourceFileID { tokens[0].range.file }

    /// The file's top-level declarations and `static if`s, in source order, the declarations that failed to parse
    /// among them.
    public var items: [FileItem]
    /// The source, as UTF-8.
    private let source: [UInt8]
    /// The source's tokens, in order, which leave out its spaces and comments.
    private let tokens: [Token]

    init(items: consuming [FileItem], source: consuming [UInt8], tokens: consuming [Token]) {
        self.items = items
        self.source = source
        self.tokens = tokens
    }

    /// The source that `range` covers as one line of Rayo, for an error to name it by: without comments or the
    /// parentheses around the whole, and with a `;` for each newline that ends a statement.
    public func spelling(of range: borrowing SourceRange) -> String {
        // The tokens that `range` covers, without the parentheses around them all.
        let start = range.start.offset
        let end = range.end.offset
        var covered = tokens.filter { token in
            token.kind != .eof && start <= token.range.start.offset && token.range.end.offset <= end
        }
        while Self.isParenthesized(covered.span) {
            covered.removeFirst()
            covered.removeLast()
        }

        // Join the tokens, writing a newline that ends a statement as a `;`, except after a `;` or before the `}` that
        // ends its block, which end the statement already.
        var spelling = ""
        var previous: Token?
        var endsStatement = false
        for token in covered {
            if token.kind == .newline {
                endsStatement = true
                continue
            }
            if let previous {
                if endsStatement, !previous.isPunct(.semicolon), !token.isPunct(.rbrace) { spelling += ";" }
                if Self.isSpaced(previous, token) { spelling += " " }
            }
            spelling += source.text(of: token.range)
            previous = token
            endsStatement = false
        }
        return spelling
    }

    /// Whether the spelling puts a space between `previous` and `next`: where the source has a gap between them,
    /// except just inside `( )` or `[ ]`, before a `,` or a `;`, and before a member's `.` that starts its own line.
    private static func isSpaced(_ previous: borrowing Token, _ next: borrowing Token) -> Bool {
        let hasGap = previous.range.end.offset < next.range.start.offset
        let opensBracket = previous.isPunct(.lparen) || previous.isPunct(.lbracket)
        let closesBracket = next.isPunct(.rparen) || next.isPunct(.rbracket)
        let separates = next.isPunct(.comma) || next.isPunct(.semicolon)
        return hasGap && !opensBracket && !closesBracket && !separates && !startsMemberLine(previous, next)
    }

    /// Whether `next` is a member's `.` that starts its own line, after `previous` ends the value it is a member of.
    /// A `.` after anything else, such as a `,`, starts an implicit member, and keeps its space.
    private static func startsMemberLine(_ previous: borrowing Token, _ next: borrowing Token) -> Bool {
        guard next.isPunct(.dot), previous.range.end.line < next.range.start.line else { return false }
        return switch previous.kind {
        case .identifier, .intLiteral, .keyword(.self), .keyword(.true), .keyword(.false): true
        case .punct(.rparen), .punct(.rbracket): true
        default: false
        }
    }

    /// Whether `tokens` start with a `(` that the last of them closes.
    private static func isParenthesized(_ tokens: borrowing Span<Token>) -> Bool {
        guard tokens.count >= 2, tokens[0].isPunct(.lparen), tokens[tokens.count - 1].isPunct(.rparen) else {
            return false
        }
        // The first `(` is closed where the depth of parentheses first falls back to zero.
        var depth = 0
        for index in tokens.indices {
            if tokens[index].isPunct(.lparen) { depth += 1 }
            if tokens[index].isPunct(.rparen) { depth -= 1 }
            if depth == 0 { return index == tokens.count - 1 }
        }
        return false
    }
}
