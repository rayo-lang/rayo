internal import RayoDiagnostics
internal import RayoSource

/// Parses a type, wherever a declaration or a statement writes one.
extension Parser {
    /// `identifier`, `'(' ')'`, `'[' int-literal 'of' type ']'` or `'*' type`.
    mutating func parseType() throws(ParseFailure) -> TypeExpr {
        let start = current.location

        // `*` makes a pointer to the type after it.
        if current.isPunct(.star) {
            return try parseNested(.type) { parser throws(ParseFailure) in
                try parser.parsePointerType(from: start)
            }
        }

        // `()` is the Void type.
        if consume(.lparen) {
            try expect(.rparen, else: ErrorCode.unclosedEmptyParentheses)
            return .void(location: location(from: start))
        }

        // `[` starts an array type.
        if current.isPunct(.lbracket) {
            return try parseNested(.type) { parser throws(ParseFailure) in
                try parser.parseArrayType(from: start)
            }
        }

        // `Self` names the type whose body it is written in.
        if consume(.Self) {
            return .named(Keyword.Self.rawValue, location: location(from: start))
        }

        // Any other type is named.
        let identifier = try expectIdentifier(else: ErrorCode.missingType)
        return .named(identifier.text, location: location(from: start))
    }

    /// At the `*` at `start`: the `*` and the type it points to.
    private mutating func parsePointerType(from start: borrowing SourceLocation) throws(ParseFailure) -> TypeExpr {
        // Take the `*`, then the type it points to.
        advance()
        let pointee = try parseType()
        return .pointer(consume pointee, location: location(from: start))
    }

    /// At the `[` at `start`: the `[`, the count, `of`, the element's type and the `]`.
    private mutating func parseArrayType(from start: borrowing SourceLocation) throws(ParseFailure) -> TypeExpr {
        // The `[` is there, since it brought the parser here.
        advance()

        // The count is an integer literal that 64 bits hold.
        guard case .intLiteral(let magnitude) = current.kind else {
            throw fail(ErrorCode.missingArrayCount)
        }
        guard case .narrow(let count) = magnitude else {
            throw fail { _ in .literalExceeds64Bits }
        }
        advance()

        // `of` is a keyword only here, so it lexes as an identifier, as it does in backticks, where it is no keyword.
        guard file.source.text(at: current.location) == ContextualKeyword.of.rawValue else {
            throw fail(ErrorCode.missingArrayOf)
        }
        advance()

        // The element's type and the `]` end the array type.
        let element = try parseType()
        try expect(.rbracket, else: ErrorCode.unclosedArrayType)
        return .array(count: count, element: consume element, location: location(from: start))
    }
}
