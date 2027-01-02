internal import RayoDiagnostics
internal import RayoSource

extension Parser {
    /// One line in an enum body can declare several cases together.
    private enum EnumItem {
        /// The cases that parsed, and the name of each that failed, nil where the parser couldn't read it.
        case cases([EnumCaseDecl], failed: [Identifier?])
        case member(Declaration)

        /// What the enum keeps of the item where it runs on past its end: its member's name.
        func failed(covering location: consuming SourceLocation) -> EnumItem {
            switch self {
            case .cases:
                // Each case that runs on has failed already, and its line was read to the end.
                self
            case .member(let member):
                .member(member.failed(covering: location))
            }
        }
    }

    /// Parses an enum starting at `enum`. One that fails as a whole keeps only its name.
    mutating func parseEnum() throws(DeclarationFailure) -> EnumDecl {
        advance()
        var name: Identifier?
        do throws(ParseFailure) {
            // Read the name, the protocols it lists and the items of the body in order.
            let identifier = try expectIdentifier(else: ErrorCode.missingEnumName)
            name = identifier
            let conformances = try parseConformances()
            let items = try parseNested(.typeBody) { parser throws(ParseFailure) in
                try parser.parseEnumBody()
            }

            // Keep the cases apart from the other members, each in source order.
            var cases: [EnumCaseDecl] = []
            var failedCases: [Identifier?] = []
            var members: [Declaration] = []
            for item in items {
                switch item {
                case .cases(let group, let failed):
                    cases += group
                    failedCases += failed
                case .member(let member):
                    members.append(member)
                }
            }

            // Make the enum from its parts.
            return EnumDecl(
                identifier: consume identifier,
                conformances: conformances,
                cases: consume cases,
                failedCases: consume failedCases,
                members: consume members,
            )
        } catch {
            throw DeclarationFailure(declaration: .failed(FailedDecl(identifier: name, kind: .type)))
        }
    }

    /// `'{' item* '}'`: an enum's body.
    private mutating func parseEnumBody() throws(ParseFailure) -> [EnumItem] {
        // A brace opens the body.
        try expect(.lbrace, else: ErrorCode.missingBlock)

        // Read its items, one to a line, and keep a member that fails as a failed declaration.
        let items: [EnumItem] = parseLines(ifUnended: ErrorCode.unendedDeclaration) {
            parser throws(DeclarationFailure) in
            try parser.parseEnumItem()
        } ifRunsOn: { item, location in
            item.failed(covering: location)
        } ifFailed: { failure, location in
            Self.failedDeclaration(failure, covering: location).map(EnumItem.member)
        }

        // The body ends with its closing brace.
        try expect(.rbrace, else: ErrorCode.unclosedBlock)
        return items
    }

    /// The cases that one `case` declares, or a member, which anything else declares as it does in a struct's body.
    private mutating func parseEnumItem() throws(DeclarationFailure) -> EnumItem {
        // A `case` takes no modifiers. Each word before it is reported, and its cases still parse.
        if tokenAfterWords.isKeyword(.case) {
            _ = try parseFuncModifiers(beganBy: .inType)
        }

        // Read the cases or the member.
        guard consume(.case) else {
            return .member(try parseDeclaration(beganBy: .inType))
        }
        return parseCases()
    }

    /// After `case`: `caseDeclaration (',' caseDeclaration)*`, up to the end of the line. One that fails, or that runs
    /// on past its end, keeps its name, and the parser goes on to the next.
    private mutating func parseCases() -> EnumItem {
        var cases: [EnumCaseDecl] = []
        var failed: [Identifier?] = []
        repeat {
            // Read the case, or keep its name where it fails.
            let start = position
            var name: Identifier?
            do throws(ParseFailure) {
                let parsed = try parseCase(naming: &name)
                // Only a comma or the end of the line can come after a case.
                guard current.isPunct(.comma) || atStatementEnd else {
                    throw fail(ErrorCode.unendedDeclaration)
                }
                cases.append(consume parsed)
            } catch {
                failed.append(name)
                skipFailedCase(openedSince: start)
            }
        } while consume(.comma)
        return .cases(consume cases, failed: consume failed)
    }

    /// `identifier ('(' payload ')')?`. Gives its name in `name` as soon as it is read.
    private mutating func parseCase(naming name: inout Identifier?) throws(ParseFailure) -> EnumCaseDecl {
        // Read the name, which the caller keeps whatever comes after it.
        let identifier = try expectIdentifier(else: ErrorCode.missingCaseName)
        name = identifier

        // Read the payload, where the case has one.
        let payload = consume(.lparen) ? try parsePayload() : []
        let covered = location(from: identifier.location)
        return EnumCaseDecl(
            identifier: consume identifier,
            payload: consume payload,
            location: covered,
        )
    }

    /// Skips the rest of a case that failed, whose first token is at `start`, up to the comma before the next case.
    /// Where nothing closes its payload, no comma can be told to be outside it, so the rest of the line is skipped.
    private mutating func skipFailedCase(openedSince start: borrowing Int) {
        // A case goes on past its name only in its payload, whose `(` comes right after the name.
        let payload = start + 1
        guard payload >= position || closers[payload] != nil else {
            recover()
            return
        }

        // Get out of the payload, whose `)` still ends it where its `(` is missing.
        leaveBrackets(openedSince: start)
        if let closing = closingParentheses[position] {
            advance(past: closing)
        }

        // Outside the payload, the next comma starts another case.
        recover(upTo: [.comma])
    }

    private mutating func parsePayload() throws(ParseFailure) -> [LabeledType] {
        guard !current.isPunct(.rparen) else {
            throw fail(ErrorCode.missingType)
        }

        return try parseList(upTo: .rparen, ifUnclosed: ErrorCode.unclosedPayload) { parser throws(ParseFailure) in
            let label = try parser.parsePayloadLabel()
            let type = try parser.parseType()
            return LabeledType(label: consume label, type: consume type)
        }
    }

    private mutating func parsePayloadLabel() throws(ParseFailure) -> Identifier? {
        guard peek().isPunct(.colon) else {
            return nil
        }

        let label = try expectIdentifier(else: ErrorCode.missingFieldName)
        advance()
        return consume label
    }
}
