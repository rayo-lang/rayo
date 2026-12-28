internal import RayoDiagnostics
internal import RayoSource

/// Recovers from a brace that is missing or is one too many, so that it gives no error at each line after it.
extension Parser {
    /// Whether the current token begins a declaration before which a function that lacks a `}` ends. Where it does,
    /// this records that such a function was found.
    mutating func isAtDeclarationInOpenFunction() -> Bool {
        // Look up only what begins a declaration, since finding the blocks' ends takes a pass of its own.
        guard let declaration = currentDeclaration(),
              blockEnds.declarationsInOpenFunctions.contains(declaration) else {
            return false
        }

        foundOpenFunction = true
        return true
    }

    /// Whether the current token begins a declaration before which a type that lacks a `}` ends.
    mutating func isAtDeclarationAfterOpenType() -> Bool {
        // Most files have no brace out of place.
        guard hasMisplacedBrace, let declaration = currentDeclaration() else {
            return false
        }
        return blockEnds.declarationsAfterOpenTypes.contains(declaration)
    }

    /// The index of the keyword of the declaration that the current token begins, or of the `static` of a `static if`
    /// of declarations. Any other token has nil.
    private mutating func currentDeclaration() -> Int? {
        // Most lines start with nothing that begins a declaration.
        guard current.startsItem else {
            return nil
        }

        // Find the keyword after the declaration's modifiers. An `extern` has its language between them.
        var keyword = position
        while let modifier = file.tokens[keyword].functionModifier {
            keyword = modifier == .extern ? (closers[keyword + 1] ?? keyword) + 1 : keyword + 1
        }

        // A `static if` may hold statements.
        if file.tokens[keyword].beginsFunctionOrType {
            return keyword
        }
        return file.tokens.span.startsStaticIf(at: position) && startsItem(at: position) ? position : nil
    }

    /// Whether the token at `index` starts a declaration, an enum's cases, or a `static if` of either, as its first
    /// item shows.
    private mutating func startsItem(at index: borrowing Int) -> Bool {
        guard file.tokens.span.startsStaticIf(at: index) else {
            return file.tokens[index].startsItem
        }

        // Each `static if` that the last search went through has the same first item, so none is searched twice.
        if !searchedStaticIfs.contains(index) {
            searchedStaticIfs = index..<file.tokens.span.firstItem(inStaticIfAt: index)
        }
        return file.tokens[searchedStaticIfs.upperBound].startsItem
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
        // The file has a `}` too many where a `{` is missing.
        guard hasMisplacedBrace, blockEnds.strayCount > 0 else {
            return
        }

        // The last line to start so, up to the first `{`, may be the arm.
        let ahead = blockEnds.ahead
        if let arm = ahead.arm[position], arm > position, isArmBody(from: ahead.openingOrEnd[arm]) {
            armsWithoutBrace = arm
        }
    }

    /// Whether a `{` that is closed stands at `opening`, and opens the body of an arm, not the arms of a `when`.
    /// Another arm follows the body, or the `}` of the `when`.
    private mutating func isArmBody(from opening: borrowing Int) -> Bool {
        guard let closing = closers[opening], !holdsArms(from: opening) else {
            return false
        }
        let next = blockEnds.ahead.item[closing + 1]
        return blockEnds.ahead.isArm[next] || file.tokens[next].isPunct(.rbrace)
    }

    /// Whether the block from the `{` at `opening` on holds the arms of a `when`, the first of which may lack its `{`.
    private mutating func holdsArms(from opening: borrowing Int) -> Bool {
        // Most first arms show by their shape, or by their body beside them.
        let ahead = blockEnds.ahead
        let first = ahead.item[opening + 1]
        guard !ahead.isArm[first], !isArmWithoutBrace(from: first) else {
            return true
        }

        // Where the block holds nothing, a line below that is indented past its `}` shows that the `}` is too many.
        guard !file.tokens[first].isPunct(.rbrace) else {
            return isIndentedBelow(ahead.item[first + 1], first)
        }

        // An arm without its `{` may have its body in the next line.
        let end = ahead.openingOrEnd[first]
        let second = file.tokens[ahead.item[end]]
        guard file.tokens[end].kind == .newline, !second.isPunct(.rbrace) else {
            return false
        }

        // The body is indented in the arm where each starts a line. An arm that starts as no statement can needs none.
        let startsLine = file.tokens[opening].location.end.line < file.tokens[first].location.start.line
        return startsLine && isIndentedBelow(ahead.item[end], first) || file.tokens[first].startsArm
    }

    /// Whether the token at `index` stands in a later line than the one at `start`, and further right.
    private func isIndentedBelow(_ index: borrowing Int, _ start: borrowing Int) -> Bool {
        let (first, second) = (file.tokens[start].location.start, file.tokens[index].location.start)
        return first.line < second.line && first.column < second.column
    }

    /// Whether the line from the token at `start` on can only be an arm of a `when` that lacks its `{`: it has a
    /// `where`, a `,`, or two expressions side by side, which are the pattern and the body.
    private mutating func isArmWithoutBrace(from start: borrowing Int) -> Bool {
        var index = copy start
        while !file.tokens[index].isPunct(.lbrace), !file.tokens[index].endsStatement {
            // The words that a condition or a loop follows may have either of their own.
            if file.tokens[index].isKeyword(.where) || file.tokens[index].isPunct(.comma) {
                let first = file.tokens[start]
                return !first.isKeyword(.for) && !first.isKeyword(.if) && !first.isKeyword(.while)
            }

            // Pass over what a bracket holds.
            let last = closers[index] ?? index
            if file.tokens[last].endsExpression, startsStatement(at: last + 1) {
                return true
            }
            index = last + 1
        }
        return false
    }

    /// Whether the token at `index` can start a statement after an expression in its line. A `.` can where it stands
    /// apart from the expression.
    private func startsStatement(at index: borrowing Int) -> Bool {
        guard file.tokens[index].isPunct(.dot) else {
            return file.tokens[index].startsStatement
        }
        let (end, start) = (file.tokens[index - 1].location.end, file.tokens[index].location.start)
        return end.line == start.line && end.column < start.column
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
    private mutating func isBlockWithoutBrace(
        from start: borrowing Int,
        holdsDeclarations: borrowing Bool = false,
    ) -> Bool {
        // A `{` further on in the line opens the block, after something that doesn't belong there. The arms of a `when`
        // have blocks of their own.
        if copy start != armsWithoutBrace, file.tokens[blockEnds.ahead.openingOrEnd[start]].isPunct(.lbrace) {
            return false
        }

        // The block holds something before its `}`.
        let first = blockEnds.ahead.item[start]
        guard !file.tokens[first].isPunct(.rbrace), file.tokens[first].kind != .eof else {
            return false
        }
        return copy holdsDeclarations ? true : blockEnds.ahead.endsBeforeDeclaration[first]
    }

    /// Parses the body of a function or a `deinit`. One that goes on after the `}` that would end it has a `}` too
    /// many, which is reported there. It fails, since its statements may stand in the wrong blocks, and is skipped.
    mutating func parseFunctionBody() throws(ParseFailure) -> Block {
        // Where the body ends, a declaration, a `}` or the end of the file comes next.
        let opening = position
        let body = try parseBlock()
        let next = file.tokens.span.firstToken(from: position)
        guard !startsItem(at: next),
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
        guard hasMisplacedBrace, current.isPunct(.rbrace), blockEnds.earlyEnds.contains(position) else {
            return false
        }
        skipStrayBrace()
        return true
    }

    /// Whether the type whose keyword is at `keyword` has members, but lacks the `{` before them.
    mutating func isTypeWithoutBrace(at keyword: borrowing Int) -> Bool {
        guard hasMisplacedBrace else {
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
