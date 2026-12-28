internal import RayoDiagnostics

/// Parses blocks and the statements in them.
extension Parser {
    mutating func parseBlock() throws(ParseFailure) -> Block {
        try measuringDepth { parser throws(ParseFailure) in
            try parser.expect(.lbrace, else: ErrorCode.missingBlock)
            let statements = parser.parseStatements()
            let closingBrace = try parser.expect(.rbrace, else: ErrorCode.unclosedBlock).location
            return Block(statements: statements, closingBrace: closingBrace, levels: parser.nesting.levels)
        }
    }

    /// Parses a block's statements, with an error statement in place of each that fails.
    private mutating func parseStatements() -> [Stmt] {
        parseLines(ifUnended: ErrorCode.unendedStatement) { parser throws(StatementFailure) in
            let statement = try parser.parseStatement()
            // A statement that runs on past its end fails whole, since the source it leaves out may change what it
            // means. It still binds the names it declares.
            if !parser.atStatementEnd {
                _ = parser.fail(ErrorCode.unendedStatement)
                throw StatementFailure(boundNames: statement.boundNames)
            }
            return statement
        } ifFailed: { failure, location in
            Stmt(kind: .error(boundNames: failure.boundNames), location: location)
        }
    }

    private mutating func parseStatement() throws(StatementFailure) -> Stmt {
        let start = current.location
        let kind = if let bindingKind = try consumeBindingKeywords() {
            StmtKind.declaration(bindingKind, try parseBindings(of: bindingKind))
        } else {
            try parseNonDeclaration()
        }
        return Stmt(kind: consume kind, location: location(from: start))
    }

    /// Consumes the words that start a declaration, when they come next, and gives the kind they declare: a `let`'s
    /// bindings never change, and a `var`'s can, and after `ref` each refers to a place instead of owning a value.
    private mutating func consumeBindingKeywords() throws(StatementFailure) -> LocalBindingKind? {
        if consume(.let) {
            return .let
        }
        if consume(.var) {
            return .var
        }
        guard consume(.ref) else {
            return nil
        }

        if consume(.let) {
            return .refLet
        }
        if consume(.var) {
            return .refVar
        }
        _ = fail(ErrorCode.missingReferenceKind)
        throw StatementFailure()
    }

    /// Parses a statement other than a declaration. It binds no name, so its failure carries none.
    private mutating func parseNonDeclaration() throws(StatementFailure) -> StmtKind {
        do throws(ParseFailure) {
            return if current.isKeyword(.if) {
                // An `if` ends with its last block, so no operator goes on from it.
                .expression(try parseStandaloneIf())
            } else if current.isKeyword(.unsafe), peek().isPunct(.lbrace) {
                // A standalone block adds one nesting level for its braces.
                .expression(try parseUnsafeBlockExpression(nested: false))
            } else if consume(.static) {
                // A `static` starts a `static if`, whose branches are blocks.
                .staticIf(try parseStaticIfStatement())
            } else if consume(.while) {
                // A `while` takes a condition and the loop's body.
                .whileStmt(condition: try parseExpression(), body: try parseNestedBlock())
            } else if consume(.for) {
                // A `for` takes a name, a subject, an optional condition and the loop's body.
                .forStmt(try parseForLoop())
            } else if consume(.break) {
                // A `break` is the whole statement.
                .breakStmt
            } else if consume(.continue) {
                // So is a `continue`.
                .continueStmt
            } else if consume(.return) {
                // A `return` takes a value, unless its statement ends right after it.
                .returnStmt(atStatementEnd ? nil : try parseExpression())
            } else if consumeDrop() {
                // `_ =` drops the value after it.
                .drop(try parseExpression())
            } else {
                // A statement that starts with none of these is an expression, or an assignment to one.
                try parseExpressionStatement()
            }
        } catch {
            throw StatementFailure()
        }
    }

    /// After the `for`: `identifier 'in' expression ('where' expression)? block`.
    private mutating func parseForLoop() throws(ParseFailure) -> ForLoop {
        // Read the header.
        let name = try expectIdentifier(else: ErrorCode.missingLoopName)
        try expect(.in, else: ErrorCode.missingLoopIn)
        let subject = try parseExpression()
        let condition = consume(.where) ? try parseExpression() : nil

        // Read the body.
        let body = try parseNestedBlock()
        return ForLoop(name: name, subject: subject, condition: condition, body: body)
    }

    /// After the `static`: a `static if` whose branches are blocks of statements.
    private mutating func parseStaticIfStatement() throws(ParseFailure) -> StaticIf<Block> {
        try parseStaticIf { parser throws(ParseFailure) in try parser.parseNestedBlock() }
    }

    /// Consumes `_ =`, which starts a statement that drops a value, when it comes next.
    private mutating func consumeDrop() -> Bool {
        // Anything but `_ =` starts some other statement.
        guard current.kind == .identifier("_"), peek().isPunct(.assign) else {
            return false
        }
        advance()
        advance()
        return true
    }

    /// An expression, or an assignment to one.
    private mutating func parseExpressionStatement() throws(ParseFailure) -> StmtKind {
        let target = try parseExpression()
        // An expression that no assignment operator follows is the whole statement.
        guard case .punct(let punct) = current.kind, let op = punct.assignOperator else {
            return .expression(consume target)
        }
        advance()
        return .assign(target: consume target, op: op, value: try parseExpression())
    }

    /// After the words that start a declaration of `kind`: `binding (',' binding)*`. A failure carries the names of the
    /// bindings before the one that failed, and that one's own.
    private mutating func parseBindings(of kind: borrowing LocalBindingKind) throws(StatementFailure) -> [Binding] {
        var bindings: [Binding] = []
        do throws(StatementFailure) {
            repeat {
                bindings.append(try parseBinding(of: kind))
            } while consume(.comma)
            return bindings
        } catch {
            throw StatementFailure(boundNames: bindings.map(\.name) + error.boundNames)
        }
    }

    /// `identifier (':' type)? ('=' expression)?`, in a declaration of `kind`. A binding that refers to a place needs
    /// its `=` and the place. A binding that fails after its name still binds it.
    private mutating func parseBinding(of kind: borrowing LocalBindingKind) throws(StatementFailure) -> Binding {
        guard let identifier = try? expectIdentifier(else: ErrorCode.missingBindingName) else {
            throw StatementFailure()
        }

        do throws(ParseFailure) {
            let type = consume(.colon) ? try parseType() : nil
            if kind.refersToPlace, !current.isPunct(.assign) {
                throw fail(ErrorCode.missingReferencedPlace)
            }
            let value = consume(.assign) ? try parseExpression() : nil
            let covered = location(from: identifier.location)
            return Binding(
                identifier: consume identifier,
                type: consume type,
                value: consume value,
                location: covered,
            )
        } catch {
            throw StatementFailure(boundNames: [identifier.text])
        }
    }
}

private extension Stmt {
    /// The names the statement binds: a declaration's, and none for any other statement.
    var boundNames: [String] {
        guard case .declaration(_, let bindings) = kind else {
            return []
        }
        return bindings.map(\.name)
    }
}
