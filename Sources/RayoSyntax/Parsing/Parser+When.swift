internal import RayoDiagnostics
internal import RayoSource

extension Parser {
    mutating func parseWhenExpression(from start: borrowing SourceRange) throws(ParseFailure) -> Expr {
        let match = try parseNested { parser throws(ParseFailure) in try parser.parseWhen() }
        return try checkedDepth(Expr(kind: .when(consume match), range: range(from: start)))
    }

    private mutating func parseWhen() throws(ParseFailure) -> WhenExpr {
        let enclosing = deepestLevel
        deepestLevel = depth
        defer { deepestLevel = max(enclosing, deepestLevel) }

        let subject = try parseExpression()
        try expect(.lbrace, else: ErrorCode.missingBlock)
        var arms: [WhenExpr.Arm] = []
        skipSeparators()
        repeat {
            let arm = try parseArm()
            arms.append(arm)
            skipSeparators()
            if arm.patterns.isEmpty { break }
        } while !current.isPunct(.rbrace) && !atEnd
        try expect(.rbrace, else: ErrorCode.unclosedBlock)
        return WhenExpr(subject: consume subject, arms: consume arms, levels: deepestLevel - depth + 1)
    }

    private mutating func parseArm() throws(ParseFailure) -> WhenExpr.Arm {
        if consume(.else) {
            return WhenExpr.Arm(patterns: [], condition: nil, body: try parseNestedBlock())
        }
        var patterns: [Expr] = []
        repeat {
            let pattern = try parseExpression()
            checkPayloadLists(pattern)
            patterns.append(consume pattern)
        } while consume(.comma)
        let condition = consume(.where) ? try parseExpression() : nil
        return WhenExpr.Arm(patterns: consume patterns, condition: consume condition, body: try parseNestedBlock())
    }

    private mutating func checkPayloadLists(_ pattern: borrowing Expr) {
        guard case .call(_, let arguments) = pattern.kind else { return }
        if arguments.isEmpty { report(.emptyCasePattern, at: pattern.range) }
        for argument in arguments { checkPayloadLists(argument.value) }
    }
}
