internal import RayoDiagnostics
internal import RayoSource

extension Parser {
    /// Parses an extension starting at `extension`, recovering at the body if the header is malformed.
    mutating func parseExtension() throws(DeclarationFailure) -> ExtensionDecl {
        // Read the header. An error there skips the rest of it.
        let keyword = advance().location
        var header: (type: TypeExpr, conformances: [Conformance])?
        do throws(ParseFailure) {
            header = (try parseType(), try parseConformances())
            refuseWhereClause()
        } catch {
            skipHeader()
        }

        // Read the body, also after a header that failed. An extension that adds nothing still writes its braces.
        let members = header != nil || current.isPunct(.lbrace) ? try? parseExtensionBody() : nil
        guard let header, let members else {
            throw DeclarationFailure(declaration: FailedDecl(identifier: nil, kind: .extension))
        }
        return ExtensionDecl(
            keyword: keyword,
            type: header.type,
            conformances: header.conformances,
            members: members,
        )
    }

    /// Reports a `where` clause after an extension's header, and skips it up to the body.
    private mutating func refuseWhereClause() {
        guard current.isKeyword(.where) else {
            return
        }
        reportError(.unsupportedWhereClause)
        recover(upTo: [.lbrace])
    }

    /// `'{' declarations '}'`: an extension's body and its members.
    private mutating func parseExtensionBody() throws(ParseFailure) -> [Declaration] {
        try parseNested(.typeBody) { parser throws(ParseFailure) in
            // A brace opens the body.
            try parser.expect(.lbrace, else: ErrorCode.missingBlock)

            // Read its members, one to a line.
            let members = parser.parseMembers(beganBy: .inExtension)

            // The body ends with its closing brace.
            try parser.expect(.rbrace, else: ErrorCode.unclosedBlock)
            return members
        }
    }
}
