internal import RayoDiagnostics
internal import RayoSource

/// Parses expressions, grouping operators by how tightly they bind.
extension Parser {
    mutating func parseExpression() throws(ParseFailure) -> Expr {
        try parseBinary(minimumLevel: 1)
    }

    /// Parses an expression whose binary operators outside parentheses all bind at `minimumLevel` or tighter.
    private mutating func parseBinary(minimumLevel: borrowing Int) throws(ParseFailure) -> Expr {
        var left = try parseUnary()
        // An operator takes the tighter ones after it as its right operand, so one level groups from the left.
        while case .punct(let punct) = current.kind, let op = punct.binaryOperator, op.level >= minimumLevel {
            advance()
            let right = try parseNested { parser throws(ParseFailure) in
                try parser.parseBinary(minimumLevel: op.level + 1)
            }
            let covered = left.range.to(right.range)
            left = try checkedDepth(Expr(kind: .binary(op, consume left, consume right), range: covered))
        }
        return left
    }

    /// `'-' int-literal`, `('copy' | 'consume') identifier ('.' member | '[' expression ']')*`,
    /// `'&' identifier postfix*`, `('mutable' | '-' | '!') unary`, or a postfix expression.
    private mutating func parseUnary() throws(ParseFailure) -> Expr {
        let start = current.range

        // A `-` right before a literal is one literal, so `-9223372036854775808` is `Int.min`.
        if current.isPunct(.minus), case .intLiteral(let digits) = peek().kind {
            advance()
            advance()
            return Expr(kind: .negativeIntLiteral(digits), range: range(from: start))
        }

        // A `copy` takes the local it copies, or a part of it at any depth.
        if consume(.copy) {
            let place = try parseNested { parser throws(ParseFailure) in
                try parser.parseNamedPlace(else: ErrorCode.missingCopiedName)
            }
            return try checkedDepth(Expr(kind: .copy(consume place), range: range(from: start)))
        }

        // A `consume` takes the local it moves, or a part of it at any depth.
        if consume(.consume) {
            let place = try parseNested { parser throws(ParseFailure) in
                try parser.parseNamedPlace(else: ErrorCode.missingConsumedName)
            }
            return try checkedDepth(Expr(kind: .consume(consume place), range: range(from: start)))
        }

        // A `&` takes what it lends: a place that starts from a name, such as a local, a part of one at any depth, or
        // a call's result.
        if consume(.ampersand) {
            let place = try parseNested { parser throws(ParseFailure) in try parser.parseLent() }
            return try checkedDepth(Expr(kind: .reference(consume place), range: range(from: start)))
        }

        // A `mutable` takes the unary expression after it, as a `-` does. Checking reports an operand that names no
        // place that can change, such as a temporary.
        if consume(.mutable) {
            let operand = try parseNested { parser throws(ParseFailure) in try parser.parseUnary() }
            return try checkedDepth(Expr(kind: .mutableReference(consume operand), range: range(from: start)))
        }

        // An `unsafe` takes the unary expression after it, as a `-` does, unless a `{` follows it, which starts an
        // `unsafe` block.
        if current.isKeyword(.unsafe), !startsUnsafeBlock {
            advance()
            let operand = try parseNested { parser throws(ParseFailure) in try parser.parseUnary() }
            return try checkedDepth(Expr(kind: .unsafe(consume operand), range: range(from: start)))
        }

        // An expression without a `-` or `!` in front is a postfix one.
        guard case .punct(let punct) = current.kind, let op = punct.unaryOperator else {
            return try parsePostfix()
        }

        // A `-` or `!` applies to the unary expression after it.
        advance()
        let operand = try parseNested { parser throws(ParseFailure) in try parser.parseUnary() }
        return try checkedDepth(Expr(kind: .unary(op, consume operand), range: range(from: start)))
    }

    /// `primary postfix*`, where a postfix is `'.' member`, `'[' expression ']'`, or `'(' arguments ')'` after a name,
    /// a member or an implicit member.
    private mutating func parsePostfix() throws(ParseFailure) -> Expr {
        // A parenthesized expression keeps the kind of the expression inside it, so `(f)` reads as the name `f`, but
        // it is no name or member, and nothing calls it until a member is taken of it.
        var isParenthesized = current.isPunct(.lparen)
        var value = try parsePrimary()

        // Each postfix applies to the value before it, so `a.b(1).c` is the `c` of the call `a.b(1)`.
        while true {
            switch current.kind {
            // A `.` takes a member of the value.
            case .punct(.dot):
                value = try parseMembers(of: value)
                isParenthesized = false

            // A `[` takes an element of the value.
            case .punct(.lbracket):
                value = try parseElement(of: value)
                isParenthesized = false

            // A `(` calls the value, where it is a name, a member or an implicit member written bare.
            case .punct(.lparen) where value.isCallable && !isParenthesized:
                value = try parseCall(to: value)

            // Anything else ends the expression.
            default:
                return value
            }
        }
    }

    /// After a `&`: the place it lends, `(identifier | 'self') postfix*`. A token other than a name first is reported,
    /// since a literal or a parenthesized expression is no place a name starts.
    private mutating func parseLent() throws(ParseFailure) -> Expr {
        guard current.startsPlaceName else { throw fail(ErrorCode.missingLentName) }
        return try parsePostfix()
    }

    /// `(identifier | 'self') ('.' member | '[' expression ']')*`: a place that starts from a name, such as
    /// `e.party[i].hp`. A token other than a name first is reported as `error`.
    private mutating func parseNamedPlace(else error: borrowing ErrorCase) throws(ParseFailure) -> Expr {
        guard current.startsPlaceName, let name = current.labelSpelling else { throw fail(error) }
        return try parseParts(of: Expr(kind: .name(consume name), range: advance().range))
    }

    /// After `base`: the parts of it that a place names, each a member after a `.` or an element between `[` and `]`,
    /// such as `.party[i].hp`.
    private mutating func parseParts(of base: consuming Expr) throws(ParseFailure) -> Expr {
        var value = base
        while true {
            switch current.kind {
            case .punct(.dot): value = try parseMembers(of: value)
            case .punct(.lbracket): value = try parseElement(of: value)
            default: return value
            }
        }
    }

    /// At the `[` that follows `base`: the `[`, the index and the `]`.
    private mutating func parseElement(of base: consuming Expr) throws(ParseFailure) -> Expr {
        advance()
        let index = try parseNested { parser throws(ParseFailure) in try parser.parseExpression() }
        try expect(.rbracket, else: ErrorCode.unclosedIndex)
        let covered = range(from: base.range)
        return try checkedDepth(Expr(kind: .element(consume base, index: consume index), range: covered))
    }

    /// After `base`: the members taken of it, each after a `.`.
    private mutating func parseMembers(of base: consuming Expr) throws(ParseFailure) -> Expr {
        var value = base

        // Each `.` takes a member of the value before it, so `a.b.c` is the `c` of `a.b`.
        while consume(.dot) {
            let (name, nameRange) = try parseMemberName()
            let covered = value.range.to(nameRange)
            value = try checkedDepth(Expr(kind: .member(consume value, name: consume name, nameRange: nameRange),
                                          range: covered))
        }
        return value
    }

    /// The member's name after a `.`, and its range.
    private mutating func parseMemberName() throws(ParseFailure) -> (String, SourceRange) {
        // A member's name is an identifier, a keyword or an integer literal; any other token is reported.
        guard let name = memberSpelling else { throw fail(ErrorCode.missingMemberName) }
        return (name, advance().range)
    }

    /// How the current token is spelled as a member's name after a `.`, when it can be one: an identifier, a keyword,
    /// or an integer literal as the source writes it.
    private var memberSpelling: String? {
        switch current.kind {
        case .intLiteral: bytes.text(of: current.range)
        default: current.labelSpelling
        }
    }

    private mutating func parsePrimary() throws(ParseFailure) -> Expr {
        switch current.kind {
        // An integer literal is the whole expression.
        case .intLiteral(let value):
            Expr(kind: .intLiteral(value), range: advance().range)

        // So is `true` or `false`.
        case .keyword(let keyword) where keyword == .true || keyword == .false:
            Expr(kind: .boolLiteral(keyword == .true), range: advance().range)

        // A name is a value's, or a callee where a `(` comes after it.
        case .identifier(let name):
            Expr(kind: .name(name), range: advance().range)

        // `Self` is the name of the type whose body it is written in, which a call makes a value of, or whose member a
        // `.` takes, and `self` the name of a method's receiver.
        case .keyword(let keyword) where keyword == .Self || keyword == .`self`:
            Expr(kind: .name(keyword.rawValue), range: advance().range)

        // A `.` with no value before it starts an implicit member.
        case .punct(.dot):
            try parseImplicitMember(from: advance().range)

        // A `(` groups the expression inside it.
        case .punct(.lparen):
            try parseParenthesized(from: advance().range)

        // A `[` starts an array literal.
        case .punct(.lbracket):
            try parseArrayLiteral(from: advance().range)

        // An `if` gives the value of the branch that runs.
        case .keyword(.if):
            try parseIfExpression(from: advance().range)
        case .keyword(.when):
            try parseWhenExpression(from: advance().range)

        // An `unsafe` before a `{` starts an `unsafe` block, which gives the value of the expression it ends in.
        case .keyword(.unsafe):
            try parseUnsafeBlockExpression(from: advance().range)

        // Any other token starts no expression.
        default:
            throw fail(ErrorCode.missingExpression)
        }
    }

    /// After the `.` at `start`: the implicit member's name.
    private mutating func parseImplicitMember(from start: borrowing SourceRange) throws(ParseFailure) -> Expr {
        let (name, _) = try parseMemberName()
        return Expr(kind: .implicitMember(name: consume name), range: range(from: start))
    }

    /// At the `(` that follows `callee`: the `(`, the arguments and the `)`.
    private mutating func parseCall(to callee: consuming Expr) throws(ParseFailure) -> Expr {
        advance()
        let arguments = try parseList(upTo: .rparen, ifUnclosed: ErrorCode.unclosedArguments) {
            parser throws(ParseFailure) in
            try parser.parseArgument()
        }
        let covered = range(from: callee.range)
        return try checkedDepth(Expr(kind: .call(callee: consume callee, arguments: consume arguments), range: covered))
    }

    /// `(label ':')? expression`, where a label may be a keyword.
    private mutating func parseArgument() throws(ParseFailure) -> Argument {
        let start = current.range
        let label = parseArgumentLabel()
        let value = try parseNested { parser throws(ParseFailure) in try parser.parseExpression() }
        return Argument(label: consume label, value: consume value, range: range(from: start))
    }

    /// Parses `label ':'` before an argument's value, when it comes next, and returns the label. `self` is reported,
    /// and kept as the label.
    private mutating func parseArgumentLabel() -> String? {
        // A value with no `label:` in front of it has no label.
        guard let spelling = current.labelSpelling, peek().isPunct(.colon) else { return nil }
        reportSelfLabel()
        advance()
        advance()
        return spelling
    }

    /// After the `[` at `start`: the array literal's elements and the `]`.
    private mutating func parseArrayLiteral(from start: borrowing SourceRange) throws(ParseFailure) -> Expr {
        let elements = try parseList(upTo: .rbracket, ifUnclosed: ErrorCode.unclosedArrayLiteral) {
            parser throws(ParseFailure) in
            try parser.parseNested { element throws(ParseFailure) in try element.parseExpression() }
        }
        return try checkedDepth(Expr(kind: .arrayLiteral(consume elements), range: range(from: start)))
    }

    /// After the `if` at `start`: the `if` as an expression.
    private mutating func parseIfExpression(from start: borrowing SourceRange) throws(ParseFailure) -> Expr {
        let ifExpr = try parseNested { parser throws(ParseFailure) in try parser.parseIf() }
        return try checkedDepth(Expr(kind: .if(consume ifExpr), range: range(from: start)))
    }

    /// After the `if`: the condition, the block, and the `else` part, when there is one.
    mutating func parseIf() throws(ParseFailure) -> IfExpr {
        // The `if` nests a level deeper than the deepest part in it, each of its blocks a level and their statements
        // included, which an `if` around this one counts in turn.
        let enclosingDeepest = deepestLevel
        deepestLevel = depth
        defer { deepestLevel = max(enclosingDeepest, deepestLevel) }

        let condition = try parseExpression()
        let then = try parseNestedBlock()
        let otherwise = consume(.else) ? try parseElse() : nil
        return IfExpr(condition: consume condition, then: consume then, otherwise: consume otherwise,
                      levels: deepestLevel - depth + 1)
    }

    /// After the `unsafe` at `start`: the `unsafe` block as an expression.
    private mutating func parseUnsafeBlockExpression(from start: borrowing SourceRange) throws(ParseFailure) -> Expr {
        let unsafeBlock = try parseNested { parser throws(ParseFailure) in try parser.parseUnsafeBlock() }
        return try checkedDepth(Expr(kind: .unsafeBlock(consume unsafeBlock), range: range(from: start)))
    }

    /// After the `unsafe`: its block.
    mutating func parseUnsafeBlock() throws(ParseFailure) -> UnsafeBlock {
        // The block nests a level deeper than the deepest part in it, as an `if` does.
        let enclosingDeepest = deepestLevel
        deepestLevel = depth
        defer { deepestLevel = max(enclosingDeepest, deepestLevel) }

        let block = try parseNestedBlock()
        return UnsafeBlock(block: consume block, levels: deepestLevel - depth + 1)
    }

    /// After the `else`: a block, or an `if` that is the one statement of the block it stands for.
    private mutating func parseElse() throws(ParseFailure) -> Block {
        // An `else` without an `if` after it takes a block of its own.
        guard current.isKeyword(.if) else { return try parseNestedBlock() }

        // The block an `else if` stands for is a level too, so each arm of a chain lies a level deeper than the last.
        let start = advance().range
        let nested = try parseNested { parser throws(ParseFailure) in
            Stmt(kind: .ifStmt(try parser.parseIf()), range: parser.range(from: start))
        }
        // The nested `if` ends with the `}` of its last block, which ends this one too.
        return Block(statements: [consume nested], closingBrace: previousRange)
    }

    /// After the `(`: an expression in parentheses and the `)`.
    private mutating func parseParenthesized(from start: borrowing SourceRange) throws(ParseFailure) -> Expr {
        let inner = try parseNested { parser throws(ParseFailure) in try parser.parseExpression() }
        try expect(.rparen, else: ErrorCode.unclosedParenthesizedExpression)
        return try checkedDepth(Expr(kind: inner.kind, range: range(from: start), levels: inner.levels + 1))
    }
}

private extension Expr {
    /// Whether a `(` after the expression calls it: a name, a member and an implicit member can be called.
    var isCallable: Bool {
        switch kind {
        case .name, .member, .implicitMember: true
        default: false
        }
    }
}

private extension BinaryOperator {
    /// How tightly the operator binds, from 1 for the loosest.
    var level: Int {
        switch self {
        case .or: 1
        case .and: 2
        case .equal, .notEqual, .less, .lessEqual, .greater, .greaterEqual: 3
        case .add, .subtract: 4
        case .multiply, .divide, .remainder: 5
        }
    }
}
