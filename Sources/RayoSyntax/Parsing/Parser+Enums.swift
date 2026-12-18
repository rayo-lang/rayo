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
            let (name, range) = try expectIdentifier(else: ErrorCode.missingEnumName)
            let items = try parseNested(.structBody) { parser throws(ParseFailure) in
                try parser.parseEnumBody()
            }
            var cases: [EnumCaseDecl] = []
            var members: [Declaration] = []
            for item in items {
                switch item {
                case .cases(let group): cases += group
                case .member(let member): members.append(member)
                }
            }
            return EnumDecl(name: consume name, nameRange: range, cases: consume cases, members: consume members)
        } catch {
            throw DeclarationFailure()
        }
    }

    private mutating func parseEnumBody() throws(ParseFailure) -> [EnumItem] {
        try expect(.lbrace, else: ErrorCode.missingBlock)
        let items: [EnumItem] = parseLines(ifUnended: ErrorCode.unendedDeclaration) {
            parser throws(DeclarationFailure) in
            try parser.parseEnumItem()
        } ifFailed: { _, _ in nil }
        try expect(.rbrace, else: ErrorCode.unclosedBlock)
        return items
    }

    private mutating func parseEnumItem() throws(DeclarationFailure) -> EnumItem {
        guard consume(.case) else { return .member(try parseDeclaration()) }
        do throws(ParseFailure) {
            var cases: [EnumCaseDecl] = []
            repeat {
                let (name, range) = try expectIdentifier(else: ErrorCode.missingCaseName)
                let payload = consume(.lparen) ? try parsePayload() : []
                cases.append(EnumCaseDecl(name: consume name, nameRange: range, payload: consume payload))
            } while consume(.comma)
            return .cases(consume cases)
        } catch {
            throw DeclarationFailure()
        }
    }

    private mutating func parsePayload() throws(ParseFailure) -> [(String?, TypeExpr)] {
        guard !current.isPunct(.rparen) else { throw fail(ErrorCode.missingType) }
        return try parseList(upTo: .rparen, ifUnclosed: ErrorCode.unclosedPayload) { parser throws(ParseFailure) in
            let label = try parser.parsePayloadLabel()
            return (consume label, try parser.parseType())
        }
    }

    private mutating func parsePayloadLabel() throws(ParseFailure) -> String? {
        guard peek().isPunct(.colon) else { return nil }
        let label = try expectIdentifier(else: ErrorCode.missingFieldName).0
        advance()
        return consume label
    }
}
