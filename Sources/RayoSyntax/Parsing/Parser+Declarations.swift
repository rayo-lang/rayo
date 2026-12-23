internal import RayoDiagnostics
internal import RayoSource

/// Parses a file's items, the `static if`s among them, and declarations: functions with their parameters, and structs
/// with their fields and members.
extension Parser {
    /// Reads all top-level items in source order.
    mutating func parseFileItemsToEnd() -> [FileItem] {
        var items = parseFileItems()

        // Resume after each unmatched closing brace.
        while !reachedEof {
            reportError(.unmatchedBrace)
            advance()

            items.append(contentsOf: parseFileItems())
        }
        return consume items
    }

    /// Parses a file's items, one to a line, up to the end of the file or a `}`.
    private mutating func parseFileItems() -> [FileItem] {
        parseLines(ifUnended: ErrorCode.unendedDeclaration) { parser throws(DeclarationFailure) in
            try parser.parseFileItem()
        } ifFailed: { failure, location in
            Self.failedDeclaration(failure, covering: location).map(FileItem.declaration)
        }
    }

    /// Parses declarations, one to a line, up to the end of the file or a `}`.
    private mutating func parseDeclarations() -> [Declaration] {
        parseLines(ifUnended: ErrorCode.unendedDeclaration) { parser throws(DeclarationFailure) in
            try parser.parseDeclaration()
        } ifFailed: { failure, location in
            Self.failedDeclaration(failure, covering: location)
        }
    }

    /// Builds a partial declaration when the parser recognized a declaration before the error.
    private static func failedDeclaration(
        _ failure: consuming DeclarationFailure,
        covering location: consuming SourceLocation,
    ) -> Declaration? {
        guard let parts = failure.parts else {
            return nil
        }

        let failed = FailedDecl(identifier: failure.identifier, parts: consume parts)
        return Declaration(kind: .failed(consume failed), location: location)
    }

    /// A top-level `static` can introduce a conditional or modify a function.
    private mutating func parseFileItem() throws(DeclarationFailure) -> FileItem {
        guard current.isKeyword(.static), !peek().isKeyword(.func), peek().functionModifier == nil else {
            return .declaration(try parseDeclaration())
        }

        advance()
        do throws(ParseFailure) {
            return .staticIf(try parseStaticIf { parser throws(ParseFailure) in try parser.parseFileBranch() })
        } catch {
            // A `static if` that fails keeps none of its items.
            throw DeclarationFailure()
        }
    }

    /// `'{' item* '}'`: a branch of a `static if` at a file's top level, a level deeper than the items around it.
    private mutating func parseFileBranch() throws(ParseFailure) -> [FileItem] {
        try parseNested { parser throws(ParseFailure) in
            try parser.expect(.lbrace, else: ErrorCode.missingBlock)
            let items = parser.parseFileItems()
            try parser.expect(.rbrace, else: ErrorCode.unclosedBlock)
            return items
        }
    }

    /// A function or type declaration.
    mutating func parseDeclaration() throws(DeclarationFailure) -> Declaration {
        // Include any modifiers in the declaration's location.
        let start = current.location
        let (modifiers, language) = try parseFuncModifiers()

        // The opening keyword determines which parts to parse.
        let kind: DeclarationKind = switch current.kind {
        case .keyword(.func):
            .function(try parseFunction(modifiers: consume modifiers, language: consume language))
        case .keyword(.struct):
            .structure(try parseStruct())
        case .keyword(.enum):
            .enumeration(try parseEnum())
        default:
            throw failedDeclaration(reporting: ErrorCode.missingDeclaration)
        }

        return Declaration(kind: consume kind, location: location(from: start))
    }

    /// Reports `error` at the current token, and gives the failure of a declaration that kept nothing.
    private mutating func failedDeclaration(reporting error: borrowing ErrorCase) -> DeclarationFailure {
        _ = fail(error)
        return DeclarationFailure()
    }

    /// Reads modifiers in source order and keeps the first occurrence of each keyword.
    private mutating func parseFuncModifiers() throws(DeclarationFailure) -> ([FuncModifier], Identifier?) {
        var modifiers: [FuncModifier] = []
        var language: Identifier?
        while let kind = current.functionModifier {
            let start = advance().location
            let argument = kind == .extern ? try parseExternLanguage() : nil
            let modifier = FuncModifier(kind: kind, location: location(from: start))

            if modifiers.contains(where: { $0.kind == kind }) {
                reportError(.repeatedModifier(modifier: kind.rawValue), at: modifier.location)
                continue
            }
            modifiers.append(consume modifier)
            if let argument {
                language = consume argument
            }
        }

        if let last = modifiers.last, !current.isKeyword(.func) {
            if last.kind == .extern {
                _ = fail(ErrorCode.missingExternFunc)
                throw failedExternalDeclaration(language: consume language)
            }
            throw failedDeclaration { ErrorCode.missingFuncAfterModifier(modifier: last.kind.rawValue, found: $0) }
        }
        return (consume modifiers, consume language)
    }

    /// Parses a function signature and checks whether the declaration requires a body.
    private mutating func parseFunction(
        modifiers: consuming [FuncModifier],
        language: consuming Identifier?
    ) throws(DeclarationFailure) -> FuncDecl {
        // Read the header, or as much of it as parses.
        advance()
        let header = parseFunctionHeader(modifiers: consume modifiers)

        // An external function has no body.
        if let language {
            rejectExternalBody()
            return try header.declaration(implementation: .external(language: consume language))
        }

        // After a header error, resume parsing only if we reached the opening brace.
        let body: Block? = if header.readToEnd || current.isPunct(.lbrace) {
            try? parseBlock()
        } else {
            nil
        }
        return try header.declaration(implementation: .body(consume body))
    }

    /// Reads the parenthesized language after `extern`.
    private mutating func parseExternLanguage() throws(DeclarationFailure) -> Identifier {
        var language: Identifier?
        do throws(ParseFailure) {
            try expect(.lparen, else: ErrorCode.missingExternLanguage)
            let identifier = try expectIdentifier(else: ErrorCode.missingExternLanguage)
            language = identifier
            try expect(.rparen, else: ErrorCode.missingExternLanguage)
            return consume identifier
        } catch {
            throw failedExternalDeclaration(language: consume language)
        }
    }

    /// Preserves the language when a malformed modifier prevents parsing the signature.
    private mutating func failedExternalDeclaration(language: consuming Identifier?) -> DeclarationFailure {
        skipHeader()
        let parts = FailedDeclParts.function(
            parameters: [],
            result: nil,
            implementation: .external(language: consume language)
        )
        return DeclarationFailure(parts: consume parts)
    }

    /// Parses a misplaced body so its own syntax errors are reported too.
    private mutating func rejectExternalBody() {
        guard current.isPunct(.lbrace) else {
            return
        }

        let start = current.location
        _ = try? parseBlock()
        reportError(.externFunctionBody, at: location(from: start))
    }

    /// Reads the name, parameter list and optional return type, keeping a placeholder for each invalid parameter.
    private mutating func parseFunctionHeader(modifiers: consuming [FuncModifier]) -> FunctionHeader {
        var header = FunctionHeader(modifiers: modifiers)
        do throws(ParseFailure) {
            header.name = try expectIdentifier(else: ErrorCode.missingFunctionName)
            try expect(.lparen, else: ErrorCode.missingParameterList)
            try parseParametersOrFields(into: &header.parameters, ifUnclosed: ErrorCode.unclosedParameters) {
                parser throws(ParseFailure) in
                try parser.parseParameter()
            }
            header.result = consume(.arrow) ? try parseType() : nil
            header.readToEnd = true
        } catch {
            skipHeader()
        }
        return header
    }

    /// `(label | '_')? identifier ':' ('mutable'? '&')? type ('=' expression)?`, where a label may be a keyword.
    private mutating func parseParameter() throws(ParseFailure) -> Param {
        // Read the parameter's parts in order; a label, convention or default value left out reads as nil.
        let start = current.location
        let writtenLabel = parseWrittenLabel()
        let identifier = try expectIdentifier(else: ErrorCode.missingParameterName)
        // Every parameter has a type.
        guard consume(.colon) else {
            throw fail(ErrorCode.missingParameterType)
        }
        let convention = parseConvention()
        let type = try parseType()
        let defaultValue = consume(.assign) ? try parseExpression() : nil

        // Without a written label, the name is the label, and a label of `_` leaves the parameter unlabeled.
        let labelSpelling = writtenLabel ?? identifier.text
        let label = labelSpelling == "_" ? nil : labelSpelling
        return Param(
            label: consume label,
            identifier: consume identifier,
            convention: convention,
            type: consume type,
            defaultValue: consume defaultValue,
            location: location(from: start),
        )
    }

    /// Reads the optional label before a parameter's local name.
    private mutating func parseWrittenLabel() -> String? {
        guard let spelling = current.labelSpelling, case .identifier = peek().kind else {
            return nil
        }

        advance()
        return spelling
    }

    /// `&` or `mutable &`, before a parameter's type, when one is written.
    private mutating func parseConvention() -> ParamConvention? {
        // A `&` alone borrows the argument.
        if consume(.ampersand) {
            return .borrowed
        }

        // A `mutable` without a `&` after it is left to be reported where a type is expected.
        if current.isKeyword(.mutable), peek().isPunct(.ampersand) {
            advance()
            advance()
            return .mutable
        }

        // Any other token starts the type.
        return nil
    }

    /// Parses a struct starting at `struct`, recovering at the body if the header is malformed.
    private mutating func parseStruct() throws(DeclarationFailure) -> StructDecl {
        // Read the header, or as much of it as parses.
        advance()
        let header = parseStructHeader()

        // A struct may leave its body out. A body that fails is reported, and kept as none.
        let members: [Declaration]? = if current.isPunct(.lbrace) {
            try? parseStructBody()
        } else {
            []
        }

        // The struct is whole where both of them are.
        return try header.declaration(members: consume members)
    }

    /// Reads a struct's header, up to its body. A field that fails is kept as a failed one, and any other error skips
    /// the rest of the header, up to the `{` of a body.
    private mutating func parseStructHeader() -> StructHeader {
        var header = StructHeader()
        do throws(ParseFailure) {
            header.name = try expectIdentifier(else: ErrorCode.missingStructName)
            // A struct may leave its fields out.
            if consume(.lparen) {
                try parseParametersOrFields(into: &header.fields, ifUnclosed: ErrorCode.unclosedFields) {
                    parser throws(ParseFailure) in
                    try parser.parseField()
                }
            }
            header.readToEnd = true
        } catch {
            skipHeader()
        }
        return header
    }

    /// At the `{` of a struct's body: `'{' declarations '}'`, the body and its members.
    private mutating func parseStructBody() throws(ParseFailure) -> [Declaration] {
        try parseNested(.typeBody) { parser throws(ParseFailure) in
            parser.advance()
            let members = parser.parseDeclarations()
            try parser.expect(.rbrace, else: ErrorCode.unclosedStructBody)
            return members
        }
    }

    /// `('var' | 'let') identifier (':' type)? ('=' expression)?`.
    private mutating func parseField() throws(ParseFailure) -> FieldDecl {
        // Read the field's parts in order; a type or default value left out reads as nil.
        let start = current.location
        let kind = try parseFieldKind()
        let identifier = try expectIdentifier(else: ErrorCode.missingFieldName)
        let type = consume(.colon) ? try parseType() : nil
        let defaultValue = consume(.assign) ? try parseExpression() : nil

        return FieldDecl(
            kind: kind,
            identifier: consume identifier,
            type: consume type,
            defaultValue: consume defaultValue,
            location: location(from: start),
        )
    }

    /// `'var'` or `'let'`, which begins a field.
    private mutating func parseFieldKind() throws(ParseFailure) -> FieldKind {
        if consume(.var) {
            // A `var` field can change.
            .var
        } else if consume(.let) {
            // A `let` field can't.
            .let
        } else {
            // Any other token begins no field.
            throw fail(ErrorCode.missingFieldKind)
        }
    }
}

private extension Token {
    var functionModifier: FuncModifier.Kind? {
        guard case .keyword(let keyword) = kind else {
            return nil
        }
        return FuncModifier.Kind(rawValue: keyword.rawValue)
    }
}

/// What the parser read of a function's header, from its modifiers to its result type.
private struct FunctionHeader: ~Copyable {
    var modifiers: [FuncModifier] = []
    var name: Identifier?
    var parameters: [HeaderItem<Param>] = []
    var result: TypeExpr?
    /// Whether the parser read the header to its end, rather than skipping the rest of it after an error.
    var readToEnd = false

    /// Builds a function when every part parsed, preserving incomplete declarations for error recovery.
    consuming func declaration(
        implementation: consuming FunctionImplementation<Block?, Identifier?>
    ) throws(DeclarationFailure) -> FuncDecl {
        guard readToEnd, let name, let parameters = parameters.allParsed(),
              let complete = implementation.complete else {
            let parts = FailedDeclParts.function(
                parameters: parameters,
                result: result,
                implementation: consume implementation
            )
            throw DeclarationFailure(parts: consume parts, identifier: name)
        }

        return FuncDecl(
            modifiers: modifiers,
            identifier: name,
            parameters: consume parameters,
            result: result,
            implementation: consume complete,
        )
    }
}

private extension FunctionImplementation where Body == Block?, Language == Identifier? {
    /// A complete declaration requires the body or language that its syntax promises.
    var complete: FunctionImplementation<Block, Identifier>? {
        switch self {
        case .body(let block):
            block.map { .body($0) }
        case .external(let language):
            language.map { .external(language: $0) }
        }
    }
}

/// What the parser read of a struct's header: its name and its fields.
private struct StructHeader: ~Copyable {
    var name: Identifier?
    var fields: [HeaderItem<FieldDecl>] = []
    /// Whether the parser read the header to its end, rather than skipping the rest of it after an error.
    var readToEnd = false

    /// The struct that the header and `members` declare. Where any part of either failed, it throws what the parser
    /// read of them.
    consuming func declaration(members: consuming [Declaration]?) throws(DeclarationFailure) -> StructDecl {
        // Every part of the header and the body must have parsed.
        guard readToEnd, let name, let fields = fields.allParsed() else {
            throw failure(members: members)
        }
        guard let members = consume members else {
            throw failure(members: nil)
        }

        // Make the struct from its parts.
        return StructDecl(
            identifier: name,
            fields: consume fields,
            members: consume members,
        )
    }

    /// The failure of a struct whose header or body failed, with what the parser read of them.
    private func failure(members: consuming [Declaration]?) -> DeclarationFailure {
        let parts = FailedDeclParts.structure(fields: fields, members: members ?? [])
        return DeclarationFailure(parts: consume parts, identifier: name)
    }
}

private extension Array {
    /// The items of a header's list, or nil where any of them failed.
    func allParsed<Item>() -> [Item]? where Element == HeaderItem<Item> {
        var parsed: [Item] = []
        for element in self {
            guard case .parsed(let item) = element else {
                return nil
            }
            parsed.append(item)
        }
        return parsed
    }
}
