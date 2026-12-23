internal import RayoDiagnostics

extension Parser {
    /// One line in an enum body can declare several cases together.
    private enum EnumItem {
        case cases([EnumCaseDecl])
        case member(Declaration)
    }

    mutating func parseEnum() throws(DeclarationFailure) -> EnumDecl {
        advance()
        do throws(ParseFailure) {
            // Read the name and the items of the body in order.
            let identifier = try expectIdentifier(else: ErrorCode.missingEnumName)
            let items = try parseNested(.typeBody) { parser throws(ParseFailure) in
                try parser.parseEnumBody()
            }

            // Keep the cases apart from the other members, each in source order.
            var cases: [EnumCaseDecl] = []
            var members: [Declaration] = []
            for item in items {
                switch item {
                case .cases(let group):
                    cases += group
                case .member(let member):
                    members.append(member)
                }
            }

            // Make the enum from its parts.
            return EnumDecl(
                identifier: consume identifier,
                cases: consume cases,
                members: consume members,
            )
        } catch {
            throw DeclarationFailure()
        }
    }

    private mutating func parseEnumBody() throws(ParseFailure) -> [EnumItem] {
        // A brace opens the body.
        try expect(.lbrace, else: ErrorCode.missingBlock)

        // Read its items, one to a line, and leave out those that fail.
        let items: [EnumItem] = parseLines(ifUnended: ErrorCode.unendedDeclaration) {
            parser throws(DeclarationFailure) in
            try parser.parseEnumItem()
        } ifFailed: { _, _ in nil }

        // The body ends with its closing brace.
        try expect(.rbrace, else: ErrorCode.unclosedBlock)
        return items
    }

    private mutating func parseEnumItem() throws(DeclarationFailure) -> EnumItem {
        // Anything but a `case` declares a member, as it does in a struct's body.
        guard consume(.case) else {
            return .member(try parseDeclaration())
        }

        // Read the cases that the line declares, separated by commas.
        do throws(ParseFailure) {
            var cases: [EnumCaseDecl] = []
            repeat {
                let identifier = try expectIdentifier(else: ErrorCode.missingCaseName)
                let payload = consume(.lparen) ? try parsePayload() : []
                let covered = location(from: identifier.location)
                let item = EnumCaseDecl(
                    identifier: consume identifier,
                    payload: consume payload,
                    location: covered,
                )
                cases.append(consume item)
            } while consume(.comma)
            return .cases(consume cases)
        } catch {
            throw DeclarationFailure()
        }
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
