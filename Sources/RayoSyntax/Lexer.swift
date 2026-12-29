public import RayoDiagnostics
public import RayoSource

extension SourceFile {
    /// Tokenizes the file and reports lexical errors. Invalid UTF-8 prevents tokenization.
    public consuming func tokenize() -> (file: TokenizedFile?, diagnostics: [Diagnostic]) {
        var lexer = Lexer(consume self)
        return lexer.tokenize()
    }
}

extension Identifier {
    /// Whether the lexer reads the whole of `text` as one identifier without backticks, and so not as a keyword.
    public static func isSpelled(by text: borrowing String) -> Bool {
        let (file, _) = SourceFile(bytes: Array(text.utf8)).tokenize()
        return file?.tokens.first?.kind == .identifier(copy text) && !text.contains("`")
    }
}

/// Turns UTF-8 source into tokens, keeping only the newlines that end statements.
private struct Lexer: ~Copyable {
    private let source: SourceFile

    private var index = 0
    private var line = 1
    private var column = 1
    /// Whether the last token is a `.`, after which digits name a member.
    private var followsDot = false
    /// The last line with an error for backticks around something other than a keyword.
    private var misquotedLine: Int?

    private var diagnostics: [Diagnostic] = []

    fileprivate init(_ source: consuming SourceFile) {
        self.source = consume source
    }

    fileprivate mutating func tokenize() -> (file: TokenizedFile?, diagnostics: [Diagnostic]) {
        guard let rawTokens = lexAll() else {
            return (nil, diagnostics)
        }

        // Keep only the newlines that end statements.
        let tokens = StatementEnds.significantNewlines(rawTokens.span)
        let file = TokenizedFile(source: source, tokens: consume tokens)
        return (consume file, diagnostics)
    }

    /// Lexes the whole file into tokens that end with `.eof`. A file that isn't UTF-8 lexes to nil, with one error at
    /// its first invalid byte.
    private mutating func lexAll() -> [Token]? {
        // A byte order mark may start the file. Its bytes count in every offset, but it takes no column.
        if matches("\u{FEFF}") {
            index += "\u{FEFF}".utf8.count
        }

        // A file that isn't UTF-8 has no characters to lex, so its one error points at the first byte that breaks it.
        if let invalid = Self.firstInvalidByte(in: source.bytes.span) {
            while index < invalid {
                advance()
            }
            let start = coordinate
            advance()
            reportError(.notUTF8, from: start)
            return nil
        }

        // Lex token after token up to the end of the file.
        var tokens: [Token] = []
        while true {
            let token = next()
            // A newline at the start of the file, or one after another newline, ends no line of code.
            if token.kind == .newline, tokens.last?.kind == .newline || tokens.isEmpty {
                continue
            }
            followsDot = token.isPunct(.dot)
            tokens.append(token)
            // The end of the file is the last token.
            if token.kind == .eof {
                return tokens
            }
        }
    }

    /// The offset of the first byte in `bytes` that isn't valid UTF-8, or nil if they all are.
    private static func firstInvalidByte(in bytes: borrowing Span<UInt8>) -> Int? {
        do throws(UTF8.ValidationError) {
            _ = try UTF8Span(validating: copy bytes)
            return nil
        } catch {
            return error.byteOffsets.lowerBound
        }
    }

    private var coordinate: SourceCoordinate { SourceCoordinate(line: line, column: column, offset: index) }

    /// The range of the file from `start` to the current coordinate.
    private func location(from start: borrowing SourceCoordinate) -> SourceLocation {
        SourceLocation(copy start, coordinate, in: source.id)
    }

    private func peek(_ ahead: borrowing Int = 0) -> UInt8? {
        let position = index + ahead
        return position < source.bytes.count ? source.bytes[position] : nil
    }

    /// Moves past the current byte, keeping the line and column on the character after it.
    private mutating func advance() {
        // A newline moves to the first column of the next line.
        if source.bytes[index] == UInt8(ascii: "\n") {
            line += 1
            column = 1
        } else if source.bytes[index] & 0xC0 != 0x80 {
            // A byte that starts a character moves one column; a UTF-8 continuation byte stays in its character's.
            column += 1
        }
        index += 1
    }

    private mutating func reportError(_ code: consuming ErrorCode, from start: borrowing SourceCoordinate) {
        diagnostics.append(Diagnostic(code, at: location(from: start)))
    }

    /// Lexes the token after any spaces and comments.
    private mutating func next() -> Token {
        // The token starts after the spaces and comments before it.
        skipTrivia()
        let start = coordinate

        // At the end of the bytes, every call lexes `.eof`.
        guard let byte = peek() else {
            return Token(.eof, SourceLocation(start, start, in: source.id))
        }
        // A newline is a token, since it may end a statement.
        if byte == UInt8(ascii: "\n") {
            advance()
            return Token(.newline, location(from: start))
        }
        // A letter or `_` starts a name or a keyword.
        if isIdentifierStart(byte) {
            return lexIdentifier(from: start)
        }
        // A digit starts a number literal.
        if isDigit(byte) {
            return lexNumber(from: start)
        }
        // A backtick starts a keyword used as a name.
        if byte == UInt8(ascii: "`") {
            return lexQuotedKeyword(from: start)
        }
        // The longest punctuation that matches wins, so `->` lexes as one token and not as `-` and `>`.
        if let (punct, length) = Punct.spellings.longestMatch(of: source.bytes.span, from: index) {
            for _ in 0..<length {
                advance()
            }
            return Token(.punct(punct), location(from: start))
        }
        // Any other character starts no token of the language.
        return lexUnexpectedCharacter(from: start)
    }

    /// Lexes the character at `start`, all of its UTF-8 bytes, as one unexpected token. A `"` takes the rest of its
    /// quoted text on the line with it.
    private mutating func lexUnexpectedCharacter(from start: borrowing SourceCoordinate) -> Token {
        // Take the character's continuation bytes with its first.
        advance()
        while let byte = peek(), byte & 0xC0 == 0x80 {
            advance()
        }
        let text = String(decoding: source.bytes[start.offset..<index], as: UTF8.self)
        let character = text.unicodeScalars[text.startIndex]

        // A `"` skips its quoted text, so that a bracket inside the quotes can't end the block the parser skips to
        // when it reports the `"`.
        if character == "\"" {
            skipQuotedText()
        }
        return Token(.unexpected(character), location(from: start))
    }

    /// Skips to just past the closing `"` on this line, a `\"` aside, or to the end of the line if there is none.
    private mutating func skipQuotedText() {
        while let byte = peek(), byte != UInt8(ascii: "\""), byte != UInt8(ascii: "\n") {
            advance()
            // A backslash escapes the character after it, unless that is the newline that ends the text.
            if byte == UInt8(ascii: "\\"), let escaped = peek(), escaped != UInt8(ascii: "\n") {
                advance()
            }
        }
        // A closing `"` belongs to the text; a newline doesn't, and is lexed next.
        if peek() == UInt8(ascii: "\"") {
            advance()
        }
    }

    /// Whether the bytes from the current one on start with `text`.
    private func matches(_ text: borrowing String) -> Bool {
        var position = index
        for byte in text.utf8 {
            // The text runs past the end of the bytes, or differs from them here.
            guard position < source.bytes.count, source.bytes[position] == byte else {
                return false
            }
            position += 1
        }
        return true
    }

    /// Skips the spaces, tabs, carriage returns and comments before the next token.
    private mutating func skipTrivia() {
        while let byte = peek() {
            // A space, tab or carriage return separates tokens and nothing more.
            if byte == UInt8(ascii: " ") || byte == UInt8(ascii: "\t") || byte == UInt8(ascii: "\r") {
                advance()
            } else if byte == UInt8(ascii: "/"), peek(1) == UInt8(ascii: "/") {
                // A line comment runs to the newline, which stays to end the line.
                while let next = peek(), next != UInt8(ascii: "\n") {
                    advance()
                }
            } else if byte == UInt8(ascii: "/"), peek(1) == UInt8(ascii: "*") {
                // A block comment runs to its matching `*/`.
                skipBlockComment()
            } else {
                // Any other byte starts a token.
                return
            }
        }
    }

    /// Skips a block comment and the comments nested in it, and reports one that the file ends inside.
    private mutating func skipBlockComment() {
        let start = coordinate
        var depth = 0
        repeat {
            // A `/*` opens a comment one level deeper.
            if matches("/*") {
                advance(); advance()
                depth += 1
            } else if matches("*/") {
                // A `*/` closes the innermost open comment.
                advance(); advance()
                depth -= 1
            } else if peek() == nil {
                // The file ends before the comment does.
                reportError(.unterminatedBlockComment, from: start)
                return
            } else {
                // Any other byte is the comment's text.
                advance()
            }
        } while depth > 0
    }

    /// Lexes a word as a keyword, or else as an identifier.
    private mutating func lexIdentifier(from start: borrowing SourceCoordinate) -> Token {
        while let byte = peek(), isIdentifierContinue(byte) {
            advance()
        }
        let word = start.offset..<index
        // A keyword is found from the word's bytes, so only an identifier's text is made into a string.
        let kind: TokenKind =
            if let keyword = Keyword.spellings.exactMatch(of: source.bytes.span, in: word) {
                .keyword(keyword)
            } else {
                .identifier(String(decoding: source.bytes[word], as: UTF8.self))
            }
        return Token(consume kind, location(from: start))
    }

    /// Lexes a keyword in backticks as an identifier. Backticks around anything else, and one that no other closes on
    /// its line, report an error and lex as `.invalid`.
    private mutating func lexQuotedKeyword(from start: borrowing SourceCoordinate) -> Token {
        // Find the backtick that closes this one.
        advance()
        var length = 0
        while let byte = peek(length), byte != UInt8(ascii: "`"), byte != UInt8(ascii: "\n") {
            length += 1
        }
        guard peek(length) == UInt8(ascii: "`") else {
            return lexUnclosedBacktick(from: start)
        }

        // Move past the text between the two, and the second.
        let text = index..<(index + length)
        while index <= text.upperBound {
            advance()
        }

        // Only a keyword goes between them.
        guard let name = quotedName(in: text) else {
            misquotedLine = start.line
            reportError(.quotedNonkeyword, from: start)
            return Token(.invalid, location(from: start))
        }
        return Token(.identifier(consume name), location(from: start))
    }

    /// The name that the keyword at `text` is in backticks, or nil where the text is no keyword. A word that is a
    /// keyword only in some places names the same without them.
    private func quotedName(in text: borrowing Range<Int>) -> String? {
        if let keyword = Keyword.spellings.exactMatch(of: source.bytes.span, in: text) {
            keyword.quotedName
        } else {
            ContextualKeyword.spellings.exactMatch(of: source.bytes.span, in: text)?.rawValue
        }
    }

    /// Lexes the backtick at `start`, which no other closes, as `.invalid` with the word after it. After an error for
    /// backticks before it on the line, it is most likely left over from them, so it reports nothing more.
    private mutating func lexUnclosedBacktick(from start: borrowing SourceCoordinate) -> Token {
        // Take the word that was to be a name.
        while let byte = peek(), isIdentifierContinue(byte) {
            advance()
        }

        // Report the backtick, unless an error stands for it.
        if misquotedLine != start.line {
            reportError(.unclosedBacktick, from: start)
        }
        return Token(.invalid, location(from: start))
    }

    /// Lexes a number literal: a float where a fraction or an exponent follows its decimal digits, and otherwise an
    /// integer in base 10, or after a `0x`, `0b` or `0o` prefix in base 16, 2 or 8. A malformed literal reports an
    /// error and lexes as `.invalid`.
    private mutating func lexNumber(from start: borrowing SourceCoordinate) -> Token {
        let radix = skipRadixPrefix()
        let prefixEnd = index
        let digits = readDigits(radix: radix)
        let float = radix == 10 ? readFractionAndExponent() : .none

        // Find what, if anything, is wrong with the literal.
        let error: ErrorCode? =
            if float == .missingExponentDigits {
                // An exponent with no digits after it. The error covers the rest of the word too.
                missingExponentDigitsError(from: start)
            } else if let byte = peek(), isIdentifierContinue(byte) {
                // A letter or a digit beyond the radix runs on from the digits; the error covers it and the rest of
                // the word.
                invalidDigitError(skippingFrom: byte, radix: radix)
            } else if digits.count == 0 {
                // A prefix with no digits after it.
                .missingDigits(prefix: String(decoding: source.bytes[start.offset..<prefixEnd], as: UTF8.self))
            } else if hasMisplacedSeparator(from: prefixEnd, radix: radix) {
                // A `_` at an end of a run of digits, as in `1_.5` or `0x_1`.
                .misplacedDigitSeparator
            } else {
                // A well-formed literal.
                nil
            }

        // A malformed literal lexes as `.invalid`, so the parser reports no second error for it.
        if let error {
            reportError(error, from: start)
            return Token(.invalid, location(from: start))
        }

        // A float keeps its digits, since its type says how they round.
        guard float == .none else {
            let text = String(decoding: source.bytes[start.offset..<index], as: UTF8.self)
            return Token(.floatLiteral(text.filter { $0 != "_" }), location(from: start))
        }

        // An integer that 64 bits can't hold keeps its digits too, since it may become a float.
        let magnitude: IntegerMagnitude =
            if digits.overflowed {
                .wide(digits: wideDigits(from: prefixEnd, radix: radix))
            } else {
                .narrow(digits.value)
            }
        return Token(.intLiteral(magnitude), location(from: start))
    }

    /// The digits in `radix` that lie between `start` and the current byte, without `_` or leading zeros. Decimal
    /// digits stay as they are, and any others are written in hexadecimal after a `0x`.
    private func wideDigits(from start: borrowing Int, radix: borrowing Int) -> String {
        // Zeros in front add nothing to the value.
        let written = source.bytes[copy start..<index].filter { $0 != UInt8(ascii: "_") }
        let digits = written.drop { $0 == UInt8(ascii: "0") }

        // The digits of a decimal literal are already as a float reads them.
        guard radix != 10 else {
            return String(decoding: digits, as: UTF8.self)
        }

        // A digit in any other radix is a whole number of bits. Regroup them in fours, from the lowest digit up.
        let bitsPerDigit = radix.trailingZeroBitCount
        var hexDigits: [String] = []
        var pending = 0
        var pendingBits = 0
        for digit in digits.reversed().compactMap(digitValue) {
            pending |= digit << pendingBits
            pendingBits += bitsPerDigit
            while pendingBits >= 4 {
                hexDigits.append(String(pending & 0xF, radix: 16))
                pending >>= 4
                pendingBits -= 4
            }
        }

        // The highest bits may be fewer than four.
        if pendingBits > 0 {
            hexDigits.append(String(pending, radix: 16))
        }
        return "0x" + hexDigits.reversed().joined()
    }

    /// What follows the decimal digits of a number literal.
    private enum FloatPart {
        /// Nothing, so the literal is an integer.
        case none
        /// A fraction, an exponent or both.
        case complete
        case missingExponentDigits
    }

    /// Reads the fraction and the exponent that follow a literal's decimal digits, where there are any.
    private mutating func readFractionAndExponent() -> FloatPart {
        // A digit after a `.` starts a fraction, but the digits that name a member take none, as in `t.0.1`.
        var part = FloatPart.none
        if !followsDot, peek() == UInt8(ascii: "."), let first = peek(1), isDigit(first) {
            advance()
            _ = readDigits(radix: 10)
            part = .complete
        }

        // An `e` starts an exponent, which may have a sign.
        guard peek() == UInt8(ascii: "e") || peek() == UInt8(ascii: "E") else {
            return part
        }
        advance()
        if peek() == UInt8(ascii: "+") || peek() == UInt8(ascii: "-") {
            advance()
        }

        // Its digits come next. A `_` before the first one is misplaced, but the exponent has digits all the same.
        var separators = 0
        while peek(separators) == UInt8(ascii: "_") {
            separators += 1
        }
        guard let first = peek(separators), isDigit(first) else {
            return .missingExponentDigits
        }
        _ = readDigits(radix: 10)
        return .complete
    }

    /// Whether a `_` between `start` and the current byte, the part of a literal after its radix prefix, stands
    /// anywhere other than between two digits in `radix`.
    private func hasMisplacedSeparator(from start: borrowing Int, radix: borrowing Int) -> Bool {
        for position in copy start..<index where source.bytes[position] == UInt8(ascii: "_") {
            // Each `_` of a run has a digit or another `_` on both sides, so the run has a digit at both ends.
            guard position > start,
                  isDigitOrSeparator(source.bytes[position - 1], radix: radix),
                  position + 1 < index,
                  isDigitOrSeparator(source.bytes[position + 1], radix: radix) else {
                return true
            }
        }
        return false
    }

    /// The error for a literal, from `start`, that ends in an exponent without digits, once the rest of the word is
    /// skipped.
    private mutating func missingExponentDigitsError(from start: borrowing SourceCoordinate) -> ErrorCode {
        let prefix = String(decoding: source.bytes[start.offset..<index], as: UTF8.self)
        while let next = peek(), isIdentifierContinue(next) {
            advance()
        }
        return .missingDigits(prefix: prefix)
    }

    /// Reads the digits of a literal in `radix` into a 64-bit value: the value, how many digits there are, and
    /// whether the value overflowed.
    private mutating func readDigits(radix: borrowing Int) -> (value: UInt64, count: Int, overflowed: Bool) {
        var value: UInt64 = 0
        var overflowed = false
        var count = 0
        while let byte = peek() {
            // An underscore separates digits and adds nothing to the value.
            if byte == UInt8(ascii: "_") {
                advance()
                continue
            }
            // The literal ends at the first byte that isn't a digit of its radix.
            guard let digit = digitValue(byte), digit < radix else {
                break
            }
            let (product, multiplyOverflowed) = value.multipliedReportingOverflow(by: UInt64(copy radix))
            let (sum, addOverflowed) = product.addingReportingOverflow(UInt64(digit))
            overflowed = overflowed || multiplyOverflowed || addOverflowed
            value = sum
            count += 1
            advance()
        }
        return (value, count, overflowed)
    }

    /// The error for a word that runs on from a literal's digits at `byte`, a letter or a digit beyond `radix`, once
    /// the rest of the word is skipped.
    private mutating func invalidDigitError(skippingFrom byte: borrowing UInt8, radix: borrowing Int) -> ErrorCode {
        while let next = peek(), isIdentifierContinue(next) {
            advance()
        }
        return .invalidDigit(digit: String(UnicodeScalar(copy byte)), base: baseName(of: radix))
    }

    /// Moves past a `0x`, `0b` or `0o` prefix, and returns the radix it names, or 10 where there is none.
    private mutating func skipRadixPrefix() -> Int {
        // Without a `0` and a byte after it, there is no prefix.
        guard peek() == UInt8(ascii: "0"), let marker = peek(1) else {
            return 10
        }

        // The byte after the `0` names the radix.
        let radix =
            switch marker {
            case UInt8(ascii: "x"):
                16
            case UInt8(ascii: "b"):
                2
            case UInt8(ascii: "o"):
                8
            default:
                10
            }

        // A prefix's two bytes are no digits of the literal.
        if radix != 10 {
            advance()
            advance()
        }
        return radix
    }
}

private func isDigit(_ byte: borrowing UInt8) -> Bool { (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(byte) }

/// Whether `byte` is a digit in `radix`, or the `_` that separates two.
private func isDigitOrSeparator(_ byte: borrowing UInt8, radix: borrowing Int) -> Bool {
    if let digit = digitValue(byte) {
        digit < radix
    } else {
        byte == UInt8(ascii: "_")
    }
}

/// The name of the base an integer literal in `radix` is written in, as an error names it, such as `binary`.
private func baseName(of radix: borrowing Int) -> String {
    switch radix {
    case 2:
        "binary"
    case 8:
        "octal"
    case 16:
        "hexadecimal"
    default:
        "decimal"
    }
}

private func isIdentifierStart(_ byte: borrowing UInt8) -> Bool {
    switch byte {
    case UInt8(ascii: "a")...UInt8(ascii: "z"),
        UInt8(ascii: "A")...UInt8(ascii: "Z"),
        UInt8(ascii: "_"):
        true
    default:
        false
    }
}

private func isIdentifierContinue(_ byte: borrowing UInt8) -> Bool {
    if isDigit(byte) {
        true
    } else {
        isIdentifierStart(byte)
    }
}

private func digitValue(_ byte: borrowing UInt8) -> Int? {
    switch byte {
    case UInt8(ascii: "0")...UInt8(ascii: "9"):
        Int(byte - UInt8(ascii: "0"))
    case UInt8(ascii: "a")...UInt8(ascii: "f"):
        Int(byte - UInt8(ascii: "a")) + 10
    case UInt8(ascii: "A")...UInt8(ascii: "F"):
        Int(byte - UInt8(ascii: "A")) + 10
    default:
        nil
    }
}
