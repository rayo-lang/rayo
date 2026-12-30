internal import RayoDiagnostics
internal import RayoSource

extension Parser {
    /// Parses an extension starting at `extension`, recovering at the body if the header is malformed.
    mutating func parseExtension() throws(DeclarationFailure) -> ExtensionDecl {
        // Read the header. An error there skips the rest of it. An extension that adds nothing still writes its braces.
        let keyword = advance().location
        var type: TypeExpr?
        var conformances: [Conformance]?
        do throws(ParseFailure) {
            let written = try parseType()
            type = endsExtendedType ? written : nil
            let listed = try parseConformances()
            refuseWhereClause()
            guard current.isPunct(.lbrace) else {
                throw fail(ErrorCode.missingBlock)
            }
            conformances = listed
        } catch {
            skipHeader()
        }

        // Read the body, also after a header that failed.
        let members = current.isPunct(.lbrace) ? try? parseExtensionBody() : nil

        // An extension with any part that failed keeps the type and the members that the parser read.
        guard let type, let conformances, let members else {
            throw DeclarationFailure(
                declaration: .failedExtension(FailedExtension(type: type, members: members ?? [])),
            )
        }
        return ExtensionDecl(keyword: keyword, type: type, conformances: conformances, members: members)
    }

    /// Whether what follows a type in an extension's header leaves it the type that the extension names. Anything else,
    /// such as a `,` or a `.`, may go on to name another type.
    private var endsExtendedType: Bool {
        [.lbrace, .colon, .less].contains { current.isPunct($0) } || current.isKeyword(.where)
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
