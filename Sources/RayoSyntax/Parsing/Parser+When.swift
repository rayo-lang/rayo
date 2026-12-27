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
            let (arms, hasFailedArm) = try parser.parseWhenArms()

            // Count the `when` as a level around them.
            return WhenExpr(
                subject: consume subject,
                arms: consume arms,
                hasFailedArm: hasFailedArm,
                levels: parser.nesting.levels + 1,
            )
        }
    }

    /// `'{' arm+ '}'`: the arms of a `when` that parsed, and whether anything among them failed. An `else` is the last.
    private mutating func parseWhenArms() throws(ParseFailure) -> (arms: [WhenExpr.Arm], hasFailedArm: Bool) {
        // A brace opens the arms.
        let opening = position
        try expect(.lbrace, else: ErrorCode.missingBlock)
        skipSeparators()

        // Read each arm up to the closing brace or past an `else`.
        var arms: [WhenExpr.Arm] = []
        var hasFailedArm = false
        repeat {
            let start = position
            do {
                // Read the arm.
                let arm = try parseArm()
                arms.append(arm)
                skipSeparators()

                // An `else` is the last.
                if arm.patterns.isEmpty {
                    break
                }
            } catch {
                // Where the arms' closing brace isn't ahead, what failed may be a statement after the `when`.
                guard let closing = closingBraceAhead(of: opening) else {
                    throw error
                }

                // Skip the arm that failed.
                skipFailedArm(openedSince: start, before: closing)
                skipSeparators()
                hasFailedArm = true
            }
        } while !current.isPunct(.rbrace) && !reachedEof

        // The arms end with their closing brace, and anything before it is reported once and skipped.
        if !consume(.rbrace) {
            let failure = fail(ErrorCode.unclosedBlock)
            guard let closing = closingBraceAhead(of: opening) else {
                throw failure
            }
            advance(past: closing)
            hasFailedArm = true
        }
        return (arms, hasFailedArm)
    }

    /// The index of the `}` that closes the block opened at `opening`, or nil where the function leaves a block open,
    /// or where the parser went past that `}` already, as it does where a bracket left open inside the block takes it.
    private mutating func closingBraceAhead(of opening: borrowing Int) -> Int? {
        guard let closing = closingBraces[copy opening], position <= closing else {
            return nil
        }
        return closing
    }

    /// Skips the rest of an arm that failed, whose first token is at `start`, up to the end of its body, or of its line
    /// where no body follows. No newline separates it from an arm that starts with `.`, so only its body tells the two
    /// apart. The arm ends at the latest before the token at `closing`, the `}` of the `when`.
    private mutating func skipFailedArm(openedSince start: borrowing Int, before closing: borrowing Int) {
        // Inside a payload that is closed, a body belongs to the payload. Where nothing closes a payload, the next body
        // outside the ones it holds is the arm's.
        let open = bracketsLeftOpen(since: start)
        let closers = closingParentheses
        let insideEach = open.dropFirst() + [position]
        let outermostClosed = zip(open.indices, insideEach).first { _, inside in closers[inside] != nil }
        var depth = outermostClosed.map { open.count - $0.0 } ?? 0

        // Skip up to the first body outside the payload, and past it.
        while position < closing, depth > 0 || !atStatementEnd {
            let token = advance()
            depth = token.bracketDepth(from: depth)
            guard depth > 0 || !token.isPunct(.rbrace) else {
                return
            }
        }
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
