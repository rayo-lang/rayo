internal import RayoDiagnostics
internal import RayoSource

/// Parses expressions, grouping operators by how tightly they bind.
extension Parser {
    mutating func parseExpression() throws(ParseFailure) -> Expr {
        try parseBinary(minimumLevel: 1)
    }

    /// Parses the expression that starts a statement. An `if` or an `unsafe` block that it starts with adds no nesting
    /// level of its own, as it would inside another expression.
    mutating func parseLeadingExpression() throws(ParseFailure) -> Expr {
        // Read the block that comes first.
        let block: Expr
        if current.isKeyword(.if) {
            block = try parseStandaloneIf()
        } else if current.isKeyword(.unsafe), isAtUnsafeBlock() {
            block = try parseStandaloneUnsafeBlock()
        } else {
            return try parseExpression()
        }

        // Go on with the postfixes and the operators after it.
        let operand = try parsePostfixes(of: consume block)
        return try parseOperators(after: consume operand, minimumLevel: 1)
    }

    /// Parses an expression whose binary operators outside parentheses all bind at `minimumLevel` or tighter.
    private mutating func parseBinary(minimumLevel: borrowing Int) throws(ParseFailure) -> Expr {
        let first = try parseUnary()
        return try parseOperators(after: consume first, minimumLevel: minimumLevel)
    }

    /// After `first`: the binary operators that bind at `minimumLevel` or tighter, each with its right operand.
    private mutating func parseOperators(
        after first: consuming Expr,
        minimumLevel: borrowing Int,
    ) throws(ParseFailure) -> Expr {
        var left = first
        // An operator takes the tighter ones after it as its right operand, so one level groups from the left.
        while case .punct(let punct) = current.kind, let op = InfixOperator(punct), op.level >= minimumLevel {
            // Read the operator, and the end and the start of the tokens on its two sides.
            let leftEnd = previousTokenLocation.end
            let operatorLocation = advance().location
            let rightStart = current.location.start

            // The operator's right operand comes next. An operator without one reports only that.
            let right = try parseNested { parser throws(ParseFailure) in
                try parser.parseBinary(minimumLevel: op.level + 1)
            }
            if case .range(let range) = op {
                checkSpacing(around: range, at: operatorLocation, from: leftEnd, to: rightStart)
            }

            // The operator and its two operands are the left operand of the next one.
            let covered = left.location.to(right.location)
            left = try checkedDepth(Expr(kind: op.expression(consume left, consume right), location: covered))
        }
        return left
    }

    /// Reports `op`, a range operator at `location`, where it touches only one of its operands, which end at `leftEnd`
    /// and start at `rightStart`. Newlines and comments count as whitespace.
    private mutating func checkSpacing(
        around op: borrowing RangeOperator,
        at location: borrowing SourceLocation,
        from leftEnd: borrowing SourceCoordinate,
        to rightStart: borrowing SourceCoordinate,
    ) {
        let touchesLeft = leftEnd.offset == location.start.offset
        let touchesRight = location.end.offset == rightStart.offset
        if touchesLeft != touchesRight {
            reportError(.unevenRangeSpacing(spelling: op.rawValue), at: copy location)
        }
    }

    /// Parses prefix operators and their operands. Member access, indexing and calls bind first.
    private mutating func parseUnary() throws(ParseFailure) -> Expr {
        let start = current.location

        // A `copy` takes the local it copies, or a part of it at any depth.
        if consume(.copy) {
            let place = try parseNested { parser throws(ParseFailure) in
                try parser.parseNamedPlace(else: ErrorCode.missingCopiedName)
            }
            return try checkedDepth(Expr(kind: .copy(consume place), location: location(from: start)))
        }

        // A `consume` takes the local it moves, or a part of it at any depth.
        if consume(.consume) {
            let place = try parseNested { parser throws(ParseFailure) in
                try parser.parseNamedPlace(else: ErrorCode.missingConsumedName)
            }
            return try checkedDepth(Expr(kind: .consume(consume place), location: location(from: start)))
        }

        // A `&` takes what it lends: a place that starts from a name, such as a local, a part of one at any depth, or
        // a call's result.
        if consume(.ampersand) {
            let place = try parseNested { parser throws(ParseFailure) in try parser.parseLent() }
            return try checkedDepth(Expr(kind: .reference(consume place), location: location(from: start)))
        }

        // A `mutable` takes the unary expression after it, as a `-` does. Checking reports an operand that names no
        // place that can change, such as a temporary.
        if consume(.mutable) {
            let operand = try parseNested { parser throws(ParseFailure) in try parser.parseUnary() }
            return try checkedDepth(Expr(kind: .mutableReference(consume operand), location: location(from: start)))
        }

        // An `unsafe` takes the unary expression after it, as a `-` does, unless a `{` follows it, which starts an
        // `unsafe` block.
        if current.isKeyword(.unsafe), !isAtUnsafeBlock() {
            advance()
            let operand = try parseNested { parser throws(ParseFailure) in try parser.parseUnary() }
            return try checkedDepth(Expr(kind: .unsafe(consume operand), location: location(from: start)))
        }

        // An expression without a `-` or `!` in front is a postfix one.
        guard case .punct(let punct) = current.kind, let op = punct.unaryOperator else {
            return try parsePostfix()
        }

        // A `-` or `!` applies to the unary expression after it.
        advance()
        let operand = try parseNested { parser throws(ParseFailure) in try parser.parseUnary() }
        return try checkedDepth(Expr(kind: .unary(op, consume operand), location: location(from: start)))
    }

    /// `primary postfix*`.
    private mutating func parsePostfix() throws(ParseFailure) -> Expr {
        let base = try parsePrimary()
        return try parsePostfixes(of: consume base)
    }

    /// After `base`: `postfix*`, each `'.' member`, `'[' expression ']'`, or `'(' arguments ')'` after a name, a member
    /// or an implicit member.
    private mutating func parsePostfixes(of base: consuming Expr) throws(ParseFailure) -> Expr {
        var value = base

        // Each postfix applies to the value before it, so `a.b(1).c` is the `c` of the call `a.b(1)`.
        while true {
            switch current.kind {
            // A `.` takes a member of the value, but the first arm of a `when` without its `{` ends the subject.
            case .punct(.dot) where position != armsWithoutBrace:
                value = try parseMembers(of: value)

            // A `[` takes an element of the value.
            case .punct(.lbracket):
                value = try parseElement(of: value)

            // Only a name written without surrounding parentheses can start a call.
            case .punct(.lparen):
                guard case .name = value.kind else {
                    return value
                }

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
        guard current.startsPlaceName else {
            throw fail(ErrorCode.missingLentName)
        }
        return try parsePostfix()
    }

    /// `(identifier | 'self') ('.' member | '[' expression ']')*`: a place that starts from a name, such as
    /// `e.party[i].hp`. A token other than a name first is reported as `error`.
    private mutating func parseNamedPlace(else error: borrowing ErrorCase) throws(ParseFailure) -> Expr {
        guard current.startsPlaceName, let name = current.labelSpelling else {
            throw fail(error)
        }

        let base = parseUnqualifiedName(consume name)
        return try parseParts(of: consume base)
    }

    /// Reads a name whose identifier spans the entire expression.
    private mutating func parseUnqualifiedName(_ text: consuming String) -> Expr {
        let location = advance().location
        let identifier = Identifier(text: consume text, location: location)
        return Expr(kind: .name(.unqualified, consume identifier), location: location)
    }

    /// After `base`: the parts of it that a place names, each a member after a `.` or an element between `[` and `]`,
    /// such as `.party[i].hp`.
    private mutating func parseParts(of base: consuming Expr) throws(ParseFailure) -> Expr {
        var value = base
        while true {
            switch current.kind {
            case .punct(.dot) where position != armsWithoutBrace:
                value = try parseMembers(of: value)
            case .punct(.lbracket):
                value = try parseElement(of: value)
            default:
                return value
            }
        }
    }

    /// At the `[` that follows `base`: the `[`, the index and the `]`.
    private mutating func parseElement(of base: consuming Expr) throws(ParseFailure) -> Expr {
        advance()
        let index = try parseNested { parser throws(ParseFailure) in try parser.parseExpression() }
        try expect(.rbracket, else: ErrorCode.unclosedIndex)
        let covered = location(from: base.location)
        return try checkedDepth(Expr(kind: .element(consume base, index: consume index), location: covered))
    }

    /// Parses a chain of member accesses starting at `base`.
    private mutating func parseMembers(of base: consuming Expr) throws(ParseFailure) -> Expr {
        var value = base

        // In `a.b.c`, the base of `c` is the entire expression `a.b`.
        while position != armsWithoutBrace, consume(.dot) {
            let identifier = try parseMemberName()
            let covered = value.location.to(identifier.location)
            let member = ExprKind.name(.explicit(consume value), consume identifier)
            value = try checkedDepth(Expr(kind: consume member, location: covered))
        }
        return value
    }

    /// Reads the identifier, keyword or number after a dot.
    private mutating func parseMemberName() throws(ParseFailure) -> Identifier {
        guard let name = memberSpelling else {
            throw fail(ErrorCode.missingMemberName)
        }

        return Identifier(text: consume name, location: advance().location)
    }

    /// How the current token is spelled as a member's name after a `.`, when it can be one: an identifier, a keyword,
    /// or an integer literal as the source writes it.
    private var memberSpelling: String? {
        switch current.kind {
        case .intLiteral:
            file.source.text(at: current.location)
        default:
            current.labelSpelling
        }
    }

    private mutating func parsePrimary() throws(ParseFailure) -> Expr {
        switch current.kind {
        // A number literal is the whole expression.
        case .intLiteral(let magnitude):
            Expr(kind: .intLiteral(magnitude), location: advance().location)
        case .floatLiteral(let digits):
            Expr(kind: .floatLiteral(digits), location: advance().location)

        // So is `true` or `false`.
        case .keyword(let keyword) where keyword == .true || keyword == .false:
            Expr(kind: .boolLiteral(keyword == .true), location: advance().location)

        // A name is a value's, or a callee where a `(` comes after it.
        case .identifier(let name):
            parseUnqualifiedName(name)

        // `Self` is the name of the type whose body it is written in, which a call makes a value of, or whose member a
        // `.` takes, and `self` the name of a method's receiver.
        case .keyword(let keyword) where keyword == .Self || keyword == .`self`:
            parseUnqualifiedName(keyword.rawValue)

        // A `.` with no value before it starts an implicit member.
        case .punct(.dot):
            try parseImplicitMember(from: advance().location)

        // A `(` groups the expression inside it.
        case .punct(.lparen):
            try parseParenthesized(from: advance().location)

        // A `[` starts an array literal.
        case .punct(.lbracket):
            try parseArrayLiteral(from: advance().location)

        // An `if` gives the value of the branch that runs.
        case .keyword(.if):
            try parseIfExpression(from: advance().location)
        case .keyword(.when):
            try parseWhenExpression(from: advance().location)

        // A block used as a value nests inside the expression that needs it.
        case .keyword(.unsafe):
            try parseUnsafeBlockExpression(from: advance().location)

        // Any other token starts no expression.
        default:
            throw fail(ErrorCode.missingExpression)
        }
    }

    /// After the `.` at `start`: the implicit member's name.
    private mutating func parseImplicitMember(from start: borrowing SourceLocation) throws(ParseFailure) -> Expr {
        // Digits name only a tuple's member, which has a base. In `.5` they are a float that lacks its first digits.
        switch current.kind {
        case .intLiteral, .floatLiteral:
            throw fail { _ in .floatWithoutLeadingDigit }
        default:
            break
        }

        // Any other member's name names an implicit member.
        let identifier = try parseMemberName()
        return Expr(kind: .name(.implicit, consume identifier), location: location(from: start))
    }

    /// At the `(` that follows `callee`: the `(`, the arguments and the `)`.
    private mutating func parseCall(to callee: consuming Expr) throws(ParseFailure) -> Expr {
        advance()
        let arguments = try parseList(upTo: .rparen, ifUnclosed: ErrorCode.unclosedArguments) {
            parser throws(ParseFailure) in
            try parser.parseArgument()
        }
        let covered = location(from: callee.location)
        let call = ExprKind.call(callee: consume callee, arguments: consume arguments)
        return try checkedDepth(Expr(kind: consume call, location: covered))
    }

    /// `(label ':')? expression`, where a label may be a keyword.
    private mutating func parseArgument() throws(ParseFailure) -> Argument {
        let start = current.location
        let label = parseArgumentLabel()
        let value = try parseNested { parser throws(ParseFailure) in try parser.parseExpression() }
        return Argument(label: consume label, value: consume value, location: location(from: start))
    }

    /// Reads an argument's label and the colon that follows it.
    private mutating func parseArgumentLabel() -> String? {
        guard let spelling = current.labelSpelling, peek().isPunct(.colon) else {
            return nil
        }

        advance()
        advance()
        return spelling
    }

    /// After the `[` at `start`: the array literal's elements and the `]`.
    private mutating func parseArrayLiteral(from start: borrowing SourceLocation) throws(ParseFailure) -> Expr {
        let elements = try parseList(upTo: .rbracket, ifUnclosed: ErrorCode.unclosedArrayLiteral) {
            parser throws(ParseFailure) in
            try parser.parseNested { element throws(ParseFailure) in try element.parseExpression() }
        }
        return try checkedDepth(Expr(kind: .arrayLiteral(consume elements), location: location(from: start)))
    }

    /// After the `if` at `start`: the `if` as an expression.
    private mutating func parseIfExpression(from start: borrowing SourceLocation) throws(ParseFailure) -> Expr {
        let ifExpr = try parseNested { parser throws(ParseFailure) in try parser.parseIf() }
        return try checkedDepth(Expr(kind: .if(consume ifExpr), location: location(from: start)))
    }

    /// At the `if` that starts a statement: the `if`, which adds no nesting level of its own.
    private mutating func parseStandaloneIf() throws(ParseFailure) -> Expr {
        let start = advance().location
        let ifExpr = try parseIf()
        return Expr(kind: .if(consume ifExpr), location: location(from: start))
    }

    /// After the `if`: the condition, the block, and the `else` part, when there is one.
    private mutating func parseIf() throws(ParseFailure) -> IfExpr {
        try measuringDepth { parser throws(ParseFailure) in
            let condition = try parser.parseExpression()
            let then = try parser.parseNestedBlock()
            let otherwise = parser.consume(.else) ? try parser.parseElse() : nil

            return IfExpr(
                condition: consume condition,
                then: consume then,
                otherwise: consume otherwise,
                levels: parser.nesting.levels + 1
            )
        }
    }

    /// After the `unsafe` at `start`: the `unsafe` block as an expression.
    private mutating func parseUnsafeBlockExpression(
        from start: borrowing SourceLocation,
    ) throws(ParseFailure) -> Expr {
        let unsafeBlock = try parseNested { parser throws(ParseFailure) in try parser.parseUnsafeBlock() }
        return Expr(kind: .unsafeBlock(consume unsafeBlock), location: location(from: start))
    }

    /// At the `unsafe` of a block that starts a statement: the block, which adds only the nesting level of its braces.
    private mutating func parseStandaloneUnsafeBlock() throws(ParseFailure) -> Expr {
        let start = advance().location
        let unsafeBlock = try parseUnsafeBlock()
        return Expr(kind: .unsafeBlock(consume unsafeBlock), location: location(from: start))
    }

    /// After the `unsafe`: the block, whose levels count from its keyword to its deepest expression.
    private mutating func parseUnsafeBlock() throws(ParseFailure) -> UnsafeBlock {
        try measuringDepth { parser throws(ParseFailure) in
            let block = try parser.parseNestedBlock()
            return UnsafeBlock(block: consume block, levels: parser.nesting.levels + 1)
        }
    }

    /// After the `else`: a block, or an `if` that is the one statement of the block it stands for.
    private mutating func parseElse() throws(ParseFailure) -> Block {
        // An `else` without an `if` after it takes a block of its own.
        guard current.isKeyword(.if) else {
            return try parseNestedBlock()
        }

        // The block an `else if` stands for is a level too, so each arm of a chain lies a level deeper than the last.
        return try parseNested { parser throws(ParseFailure) in
            try parser.measuringDepth { inner throws(ParseFailure) in
                let nested = try inner.parseStandaloneIf()

                // The nested `if` ends with the `}` of its last block, which ends this one too.
                let location = nested.location
                let statement = Stmt(kind: .expression(consume nested), location: location)
                return Block(
                    statements: [consume statement],
                    closingBrace: inner.previousTokenLocation,
                    levels: inner.nesting.levels,
                )
            }
        }
    }

    /// After the `(`: an expression in parentheses and the `)`.
    private mutating func parseParenthesized(from start: borrowing SourceLocation) throws(ParseFailure) -> Expr {
        let inner = try parseNested { parser throws(ParseFailure) in try parser.parseExpression() }
        try expect(.rparen, else: ErrorCode.unclosedParenthesizedExpression)
        let grouped = Expr(kind: .parenthesized(consume inner), location: location(from: start))
        return try checkedDepth(consume grouped)
    }
}

/// An operator between two expressions: one that computes a value, or one that makes a range.
private enum InfixOperator {
    case binary(BinaryOperator)
    case range(RangeOperator)

    /// The operator that `punct` is between two expressions, or nil where it is none.
    init?(_ punct: borrowing Punct) {
        if let op = punct.binaryOperator {
            self = .binary(op)
        } else if let op = punct.rangeOperator {
            self = .range(op)
        } else {
            return nil
        }
    }

    /// How tightly the operator binds, from 1 for the loosest.
    var level: Int {
        switch self {
        case .binary(let op):
            op.level
        case .range:
            4
        }
    }

    /// The expression that the operator makes of `left` and `right`.
    func expression(_ left: consuming Expr, _ right: consuming Expr) -> ExprKind {
        switch self {
        case .binary(let op):
            .binary(op, left, right)
        case .range(let op):
            .range(op, left, right)
        }
    }
}

private extension BinaryOperator {
    /// How tightly the operator binds, from 1 for the loosest. A range operator binds at 4, between a comparison and an
    /// addition.
    var level: Int {
        switch self {
        case .or:
            1
        case .and:
            2
        case .equal,
            .notEqual,
            .less,
            .lessEqual,
            .greater,
            .greaterEqual:
            3
        case .add, .subtract:
            5
        case .multiply, .divide, .remainder:
            6
        }
    }
}
