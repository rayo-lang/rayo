internal import RayoDiagnostics
internal import RayoSource

/// Parses a type, wherever a declaration or a statement writes one.
extension Parser {
    /// `identifier`, `'(' ')'`, `'[' int-literal 'of' type ']'` or `'*' type`.
    mutating func parseType() throws(ParseFailure) -> TypeExpr {
        let start = current.range

        // `*` makes a pointer to the type after it.
        if consume(.star) {
            let pointee = try parseType()
            return .pointer(consume pointee, range: range(from: start))
        }
        // `()` is the Void type.
        if consume(.lparen) {
            try expect(.rparen, else: ErrorCode.unclosedEmptyParentheses)
            return .void(range: range(from: start))
        }
        // `[` starts an array type.
        if current.isPunct(.lbracket) {
            return try parseNested(.arrayType) { parser throws(ParseFailure) in try parser.parseArrayType(from: start) }
        }

        // `Self` names the type whose body it is written in.
        if consume(.Self) { return .named(Keyword.Self.rawValue, range: range(from: start)) }

        // Any other type is named.
        let (name, _) = try expectIdentifier(else: ErrorCode.missingType)
        return .named(consume name, range: range(from: start))
    }

    /// At the `[` at `start`: the `[`, the count, `of`, the element's type and the `]`.
    private mutating func parseArrayType(from start: borrowing SourceRange) throws(ParseFailure) -> TypeExpr {
        advance()

        // The count is an integer literal.
        guard case .intLiteral(let count) = current.kind else { throw fail(ErrorCode.missingArrayCount) }
        advance()

        // `of` is a word only here, so it lexes as an identifier.
        guard current.kind == .identifier("of") else { throw fail(ErrorCode.missingArrayOf) }
        advance()

        let element = try parseType()
        try expect(.rbracket, else: ErrorCode.unclosedArrayType)
        return .array(count: count, element: consume element, range: range(from: start))
    }
}
