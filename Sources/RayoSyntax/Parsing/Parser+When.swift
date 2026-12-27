internal import RayoDiagnostics
internal import RayoSource

/// Parses `when` expressions and their arms.
extension Parser {
    /// Parses the rest of a `when` that starts at `start`, whose keyword is read.
    mutating func parseWhenExpression(from start: borrowing SourceLocation) throws(ParseFailure) -> Expr {
        // Read the subject and the arms, a level below what the `when` stands in.
        let match = try parseNested { parser throws(ParseFailure) in try parser.parseWhen() }

        // Make the expression, where everything in it nests within the limit.
        return try checkedDepth(Expr(kind: .when(consume match), location: location(from: start)))
    }

    /// After the `when`: `expression '{' arm+ '}'`.
    private mutating func parseWhen() throws(ParseFailure) -> WhenExpr {
        try measuringDepth { parser throws(ParseFailure) in
            // Read the subject and the arms.
            let subject = try parser.parseExpression()
            let arms = try parser.parseWhenArms()

            // Count the `when` as a level around them.
            return WhenExpr(
                subject: consume subject,
                arms: consume arms,
                levels: parser.nesting.levels + 1,
            )
        }
    }

    /// `'{' arm+ '}'`: the arms of a `when`, of which an `else` is the last.
    private mutating func parseWhenArms() throws(ParseFailure) -> [WhenExpr.Arm] {
        // A brace opens the arms.
        try expect(.lbrace, else: ErrorCode.missingBlock)
        skipSeparators()

        // Read each arm, up to the closing brace or an `else`.
        var arms: [WhenExpr.Arm] = []
        repeat {
            // Read the arm.
            let arm = try parseArm()
            arms.append(arm)
            skipSeparators()

            // An `else` is the last.
            if arm.patterns.isEmpty {
                break
            }
        } while !current.isPunct(.rbrace) && !reachedEof

        // The arms end with their closing brace.
        try expect(.rbrace, else: ErrorCode.unclosedBlock)
        return consume arms
    }

    /// `(expression (',' expression)* ('where' expression)? | 'else') block`.
    private mutating func parseArm() throws(ParseFailure) -> WhenExpr.Arm {
        // An `else` has neither patterns nor a guard.
        if consume(.else) {
            return WhenExpr.Arm(patterns: [], condition: nil, body: try parseNestedBlock())
        }

        // Read the patterns, any of which selects the arm.
        var patterns: [Expr] = []
        repeat {
            let pattern = try parseExpression()
            checkPayloadLists(pattern)
            patterns.append(consume pattern)
        } while consume(.comma)

        // Read the guard, where there is one, and the body.
        let condition = consume(.where) ? try parseExpression() : nil
        return WhenExpr.Arm(patterns: consume patterns, condition: consume condition, body: try parseNestedBlock())
    }

    /// Reports each empty payload list in `pattern`. A pattern that matches nothing in the payload is written without
    /// the list.
    private mutating func checkPayloadLists(_ pattern: borrowing Expr) {
        // Only a pattern that writes a payload has a list.
        guard case .call(_, let arguments) = pattern.unparenthesized.kind else {
            return
        }

        // Report this one's list, and those of the patterns inside it.
        if arguments.isEmpty {
            reportError(.emptyCasePattern, at: pattern.location)
        }
        for argument in arguments {
            checkPayloadLists(argument.value)
        }
    }
}
