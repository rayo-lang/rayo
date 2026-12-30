public import RayoSource

/// Reserved words. Other words, such as `borrows`, lex as identifiers.
public enum Keyword: String, Sendable, CaseIterable {
    case `enum`
    case `case`
    case when
    case `where`

    case `let`
    case `var`
    case `func`
    case `struct`
    case `if`
    case `else`
    case `while`
    case `for`
    case `in`
    case `break`
    case `continue`
    case `return`
    case copy
    case `true`
    case `false`

    case consume
    case consuming
    case `deinit`
    case `self`
    case `Self`
    case mutable
    case mutating
    case ref
    case unsafe
    case extern
    case `static`

    // The language gives these words a meaning that the compiler doesn't support yet. Each is reserved ahead of it, so
    // a program that compiles keeps its names when the meaning arrives.
    case const
    case task
    case `protocol`
    case `extension`
    case `typealias`
    case `associatedtype`
    case `import`
    case `public`
    case `private`
    case `init`
    case `subscript`

    case `guard`
    case `repeat`
    case `throw`
    case `try`
    case `catch`
    case `do`
    case `defer`

    case borrow
    case `any`
    case some
    case with
    case await
    case unchecked
    case alloc
    case `as`
    case `is`
    case `nil`

    static let spellings = SpellingIndex<Keyword>()

    /// The name that the keyword is in backticks, which it keeps as part of its text, apart from the keyword itself.
    var quotedName: String { "`\(rawValue)`" }

    /// Whether the keyword after a `.` names a member that a program declares by that name. `hasBase` says whether a
    /// value or a type comes before the `.`.
    func namesMember(hasBase: borrowing Bool) -> Bool {
        switch self {
        // These are a type's initializers, its `deinit` and the type itself.
        case .`init`,
            .deinit,
            .`self`:
            false
        // An `alloc` after a base begins an allocation.
        case .alloc:
            !hasBase
        default:
            true
        }
    }

    /// Whether the keyword begins a function, an initializer, a `deinit`, a type or an extension, where it isn't a
    /// name.
    var beginsDeclaration: Bool {
        switch self {
        case .func,
            .`init`,
            .deinit,
            .struct,
            .enum,
            .extension:
            true
        default:
            false
        }
    }

    /// Whether the keyword is a modifier of declarations that the parser doesn't read yet.
    var isUnreadModifier: Bool {
        switch self {
        case .public,
            .private,
            .task,
            .alloc,
            .unsafe:
            true
        default:
            false
        }
    }

    /// Whether an expression can start with the keyword, as `if` and `Self` can.
    var startsExpression: Bool {
        switch self {
        case .true,
            .false,
            .`self`,
            .Self,
            .copy,
            .consume,
            .mutable,
            .unsafe,
            .if,
            .when,
            .try,
            .await,
            .alloc,
            .nil:
            true
        case .enum,
            .case,
            .where,
            .let,
            .var,
            .func,
            .struct,
            .else,
            .while,
            .for,
            .in,
            .break,
            .continue,
            .return,
            .consuming,
            .deinit,
            .mutating,
            .ref,
            .extern,
            .static,
            .const,
            .task,
            .protocol,
            .extension,
            .typealias,
            .associatedtype,
            .import,
            .public,
            .private,
            .`init`,
            .subscript,
            .guard,
            .repeat,
            .throw,
            .catch,
            .do,
            .defer,
            .borrow,
            .any,
            .some,
            .with,
            .unchecked,
            .as,
            .is:
            false
        }
    }
}

/// Words that are keywords only in some places, and names anywhere else. Each lexes as an identifier.
enum ContextualKeyword: String, CaseIterable {
    case mutate
    case get
    case set
    case move
    case of
    case error
    case prefix
    case union
    case borrows
    case outlives

    static let spellings = SpellingIndex<ContextualKeyword>()
}

/// Punctuation and operators. The lexer takes the longest match.
public enum Punct: String, Sendable, CaseIterable {
    case lparen = "("
    case rparen = ")"
    case lbrace = "{"
    case rbrace = "}"
    case lbracket = "["
    case rbracket = "]"

    case comma = ","
    case colon = ":"
    case semicolon = ";"
    case bang = "!"
    case tilde = "~"
    case dot = "."
    case ampersand = "&"

    case arrow = "->"
    case assign = "="

    case plus = "+"
    case minus = "-"
    case star = "*"
    case slash = "/"
    case percent = "%"

    case less = "<"
    case greater = ">"
    case lessEqual = "<="
    case greaterEqual = ">="

    case equal = "=="
    case notEqual = "!="

    case halfOpenRange = "..<"
    case closedRange = "..."

    case andAnd = "&&"
    case orOr = "||"

    case plusAssign = "+="
    case minusAssign = "-="
    case starAssign = "*="
    case slashAssign = "/="
    case percentAssign = "%="

    static let spellings = SpellingIndex<Punct>()

    /// Whether a keyword after the punctuation is a name: a label after a `(` or a `,`, or a member after a `.`.
    var precedesName: Bool {
        switch self {
        case .lparen, .comma, .dot:
            true
        default:
            false
        }
    }

    // Each operator is picked by its case, not found from its spelling, since matching strings costs the lexer and the
    // parser a search on every token they ask about.
    var unaryOperator: UnaryOperator? {
        switch self {
        case .minus:
            .negate
        case .bang:
            .not
        default:
            nil
        }
    }

    var binaryOperator: BinaryOperator? {
        switch self {
        case .plus:
            .add
        case .minus:
            .subtract
        case .star:
            .multiply
        case .slash:
            .divide
        case .percent:
            .remainder
        case .equal:
            .equal
        case .notEqual:
            .notEqual
        case .less:
            .less
        case .lessEqual:
            .lessEqual
        case .greater:
            .greater
        case .greaterEqual:
            .greaterEqual
        case .andAnd:
            .and
        case .orOr:
            .or
        default:
            nil
        }
    }

    var rangeOperator: RangeOperator? {
        switch self {
        case .halfOpenRange:
            .halfOpen
        case .closedRange:
            .closed
        default:
            nil
        }
    }

    var assignOperator: AssignOperator? {
        switch self {
        case .assign:
            .assign
        case .plusAssign:
            .add
        case .minusAssign:
            .subtract
        case .starAssign:
            .multiply
        case .slashAssign:
            .divide
        case .percentAssign:
            .remainder
        default:
            nil
        }
    }
}

public enum TokenKind: Sendable, Hashable {
    /// A name, as `Identifier.text` holds it.
    case identifier(String)
    case keyword(Keyword)
    /// The digits' value. A `-` in front is a separate token.
    case intLiteral(IntegerMagnitude)
    /// The digits as the source writes them, with their `.` and their exponent and without `_`, as `1000.25e-3`. They
    /// are rounded only once their type is known.
    case floatLiteral(String)
    case punct(Punct)
    case newline
    case eof
    /// Text the lexer reported an error for, which needs no second report.
    case invalid
    /// A character no token starts with, which the lexer leaves for the parser to report.
    case unexpected(Unicode.Scalar)
}

public struct Token: Sendable, Hashable, CustomStringConvertible {
    public var kind: TokenKind
    public var location: SourceLocation

    public init(_ kind: consuming TokenKind, _ location: consuming SourceLocation) {
        self.kind = kind
        self.location = location
    }

    public var description: String {
        switch kind {
        case .identifier(let name):
            name
        case .keyword(let keyword):
            keyword.rawValue
        case .intLiteral(let magnitude):
            magnitude.description
        case .floatLiteral(let digits):
            digits
        case .punct(let punct):
            punct.rawValue
        case .newline:
            "newline"
        case .eof:
            "end of file"
        case .invalid:
            "invalid token"
        case .unexpected(let character):
            String(character)
        }
    }

    public func isPunct(_ punct: borrowing Punct) -> Bool { kind == .punct(copy punct) }
    public func isKeyword(_ keyword: borrowing Keyword) -> Bool { kind == .keyword(copy keyword) }

    /// The name that a place starts from, when the token is one: an identifier, or `self`.
    var placeName: String? {
        switch kind {
        case .identifier(let name):
            name
        case .keyword(.`self`):
            Keyword.`self`.rawValue
        default:
            nil
        }
    }

    /// The name of a member that the token is after a `.`, when it can be one: any identifier or keyword is one.
    /// `hasBase` says whether a value or a type comes before the `.`.
    func memberName(hasBase: borrowing Bool) -> String? {
        switch kind {
        case .identifier(let name):
            name
        // A keyword is the name that it is in backticks, unless it has a meaning of its own there. Its word alone is
        // then no name.
        case .keyword(let keyword):
            keyword.namesMember(hasBase: hasBase) ? keyword.quotedName : keyword.rawValue
        default:
            nil
        }
    }

    /// The argument label that the token is, when it can be one: the word of any identifier or keyword.
    var label: String? {
        switch kind {
        case .identifier(let name):
            name.withoutBackticks
        case .keyword(let keyword):
            keyword.rawValue
        default:
            nil
        }
    }

    /// Whether the token ends a statement or a declaration: a newline, a `;`, the `}` of its block, or the end of the
    /// file.
    var endsStatement: Bool { kind == .newline || kind == .eof || isPunct(.semicolon) || isPunct(.rbrace) }
}
