internal import RayoDiagnostics
internal import RayoSource

/// Recovers from a brace that is missing or is one too many, so that it gives no error at each line after it.
extension Parser {
    /// Whether the current token begins a declaration inside a function that lacks a `}`, which so ends before it.
    mutating func isAtDeclarationInOpenFunction() -> Bool {
        // Most lines start with nothing that begins a declaration.
        guard current.startsItem else {
            return false
        }

        // Find the keyword after the declaration's modifiers. An `extern` has its language between them.
        var keyword = position
        while let modifier = file.tokens[keyword].functionModifier {
            keyword = modifier == .extern ? (closers[keyword + 1] ?? keyword) + 1 : keyword + 1
        }

        // Look up only what begins a declaration, since finding the blocks' ends takes a pass of its own.
        let isAtStaticIf = file.tokens.span.beginsStaticIfOfDeclarations(at: position)
        guard isAtStaticIf || file.tokens[keyword].beginsFunctionOrType else {
            return false
        }
        return blockEnds.declarationsInOpenFunctions.contains(isAtStaticIf ? position : keyword)
    }

    /// Consumes the `{` that opens a block, or reports that it is missing. Where that leaves a `}` further on without a
    /// `{`, the block is read up to that `}`, as though its `{` were there. `holdsDeclarations` says whether functions
    /// and types may stand in the block.
    mutating func expectOpeningBrace(holdsDeclarations: borrowing Bool = false) throws(ParseFailure) {
        // Most blocks have theirs.
        guard !consume(.lbrace) else {
            return
        }

        // Without a block to read, the construct that needs it fails.
        let failure = fail(ErrorCode.missingBlock)
        guard blockEnds.strayCount > 0, isBlockWithoutBrace(from: position, holdsDeclarations: holdsDeclarations) else {
            throw failure
        }
        blockEnds.strayCount -= 1
    }

    /// At the subject of a `when`: finds the first arm where the `{` before it is missing. The arm starts a line with a
    /// `.` or an `else`, so it joins the subject's line, and a `.` would read as a member of the subject.
    mutating func findArmsWithoutBrace() {
        // The last line to start so outside brackets, up to the first `{`, may be the arm. One after a `,` goes on with
        // the arm's patterns.
        var firstArm: Int?
        var depth = 0
        var index = position
        while !file.tokens[index].isPunct(.lbrace) {
            let token = file.tokens[index]
            guard !token.endsStatement else {
                return
            }
            if token.isPunct(.lparen) || token.isPunct(.lbracket) {
                depth += 1
            } else if token.isPunct(.rparen) || token.isPunct(.rbracket) {
                depth -= 1
            } else if depth == 0, index > position, token.startsArm {
                let previous = file.tokens[index - 1]
                let startsLine = previous.location.end.line < token.location.start.line
                firstArm = startsLine && !previous.isPunct(.comma) ? index : firstArm
            }
            index += 1
        }

        // The file has a `}` too many where a `{` is missing.
        guard let firstArm, blockEnds.strayCount > 0, isArmBody(from: index) else {
            return
        }
        armsWithoutBrace = firstArm
    }

    /// Whether the block from the `{` at `opening` is the body of an arm, and not the arms of a `when`. Another arm
    /// follows it, or the `}` of the `when`.
    private mutating func isArmBody(from opening: borrowing Int) -> Bool {
        guard let closing = closers[opening] else {
            return false
        }
        let next = file.tokens[file.tokens.span.firstToken(from: closing + 1)]
        let holdsArms = file.tokens[file.tokens.span.firstToken(from: opening + 1)].startsArm
        return next.startsArm || next.isPunct(.rbrace) && !holdsArms
    }

    /// At an `unsafe`: whether a block follows it, whose `{` may be missing at the end of the line.
    mutating func isAtUnsafeBlock() -> Bool {
        // Most `unsafe`s have a `{` or an expression after them.
        guard peek().kind == .newline else {
            return peek().isPunct(.lbrace)
        }
        return blockEnds.strayCount > 0 && isBlockWithoutBrace(from: position + 1)
    }

    /// Whether what comes from the token at `start` on reads as the inside of a block, up to its `}`.
    private mutating func isBlockWithoutBrace(from start: borrowing Int, holdsDeclarations: Bool = false) -> Bool {
        // A `{` further on in the line opens the block, after something that doesn't belong there. The arms of a `when`
        // have blocks of their own.
        var lineEnd = copy start
        while copy start != armsWithoutBrace, !file.tokens[lineEnd].endsStatement {
            if file.tokens[lineEnd].isPunct(.lbrace) {
                return false
            }
            lineEnd += 1
        }

        // The block holds something before its `}`.
        let first = file.tokens.span.firstToken(from: copy start)
        guard !file.tokens[first].isPunct(.rbrace), file.tokens[first].kind != .eof else {
            return false
        }
        return holdsDeclarations || blockEnds.endsBeforeDeclaration[first]
    }

    /// Parses the body of a function or a `deinit`. One that goes on after the `}` that would end it has a `}` too
    /// many, which is reported there. It fails, since its statements may stand in the wrong blocks, and is skipped.
    mutating func parseFunctionBody() throws(ParseFailure) -> Block {
        // Where the body ends, a declaration, a `}` or the end of the file comes next.
        let opening = position
        let body = try parseBlock()
        let next = file.tokens.span.firstToken(from: position)
        guard !file.tokens.span.startsItem(at: next),
              !file.tokens[next].isPunct(.rbrace),
              file.tokens[next].kind != .eof else {
            return body
        }

        // Anything else belongs to the body where one more `}` ends it, and nowhere where none does.
        guard blockEnds.earlyEnds.contains(position - 1), let closing = blockEnds.closing[opening] else {
            return body
        }
        reportStrayBrace(at: previousTokenLocation)
        advance(past: closing)
        throw ParseFailure()
    }

    /// Where the current token is a `}` that would end a type before the last of its members: reports it, moves past
    /// it, and gives true.
    mutating func skipEarlyTypeEnd() -> Bool {
        guard hasStrayBrace, current.isPunct(.rbrace), blockEnds.earlyEnds.contains(position) else {
            return false
        }
        skipStrayBrace()
        return true
    }

    /// Whether the type whose keyword is at `keyword` has members, but lacks the `{` before them.
    mutating func isTypeWithoutBrace(at keyword: borrowing Int) -> Bool {
        guard hasStrayBrace else {
            return false
        }
        return blockEnds.typesWithoutBrace.contains(copy keyword)
    }

    /// At a `}` that has no `{`: reports it, and moves past it.
    mutating func skipStrayBrace() {
        reportStrayBrace(at: current.location)
        advance()
    }

    /// Reports the `}` at `location`, which is one too many.
    private mutating func reportStrayBrace(at location: consuming SourceLocation) {
        reportError(.unmatchedBrace, at: location)
        blockEnds.strayCount -= 1
    }
}

extension Token {
    /// Whether the token can start an arm of a `when` and no statement: the `.` of a case, or an `else`.
    fileprivate var startsArm: Bool { isPunct(.dot) || isKeyword(.else) }

    /// Whether the token starts a declaration, an enum's cases or a `static if`.
    var startsItem: Bool { isKeyword(.case) || beginsFunctionOrType || functionModifier != nil }

    /// Whether the token is the keyword of a function, a `deinit` or a type, where it isn't a name.
    var beginsFunctionOrType: Bool {
        if case .keyword(let keyword) = kind {
            keyword.declaresFunctionOrType
        } else {
            false
        }
    }
}
