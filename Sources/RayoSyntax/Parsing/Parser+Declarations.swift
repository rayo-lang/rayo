internal import RayoDiagnostics
internal import RayoSource

/// Parses a file's items, the `static if`s among them, and declarations: functions with their parameters, `deinit`s,
/// and structs with their fields and members.
extension Parser {
    /// Reads all top-level items in source order.
    mutating func parseFileItemsToEnd() -> [FileItem] {
        var items = parseFileItems()

        // Resume after each unmatched closing brace.
        while !reachedEof {
            skipStrayBrace()
            items.append(contentsOf: parseFileItems())
        }
        return consume items
    }

    /// Parses a file's items, one to a line, up to the end of the file or a `}`.
    private mutating func parseFileItems() -> [FileItem] {
        parseLines(ifUnended: ErrorCode.unendedDeclaration) { parser throws(FileItemFailure) in
            try parser.parseFileItem()
        } ifFailed: { failure, location in
            switch failure {
            case .declaration(let failed):
                Self.failedDeclaration(failed, covering: location).map(FileItem.declaration)
            case .staticIf(let items):
                .failedStaticIf(items)
            }
        }
    }

    /// Parses a type's declarations, one to a line, up to the end of the file or a `}`. Where the type lacks its `}`,
    /// they end before the next declaration that isn't indented in it.
    private mutating func parseDeclarations() -> [Declaration] {
        parseLines(
            until: { parser in parser.isAtDeclarationAfterOpenType() },
            ifUnended: ErrorCode.unendedDeclaration,
        ) { parser throws(DeclarationFailure) in
            try parser.parseDeclaration(beganBy: .inType)
        } ifFailed: { failure, location in
            Self.failedDeclaration(failure, covering: location)
        }
    }

    /// The declaration to keep in place of the source at `location`, where the parser recognized one before the error.
    static func failedDeclaration(
        _ failure: borrowing DeclarationFailure,
        covering location: consuming SourceLocation,
    ) -> Declaration? {
        guard let failed = failure.declaration else {
            return nil
        }
        return Declaration(kind: .failed(failed), location: location)
    }

    /// A top-level `static` can introduce a conditional or modify a function. It is an error on a `deinit`.
    private mutating func parseFileItem() throws(FileItemFailure) -> FileItem {
        // Where no `static if` can start, the item is a declaration.
        guard current.isKeyword(.static), !peek().takesModifiers, peek().functionModifier == nil else {
            do throws(DeclarationFailure) {
                return .declaration(try parseDeclaration(beganBy: .inFile))
            } catch {
                throw .declaration(error)
            }
        }

        // Without an `if`, nothing says what the `static` starts.
        advance()
        guard current.isKeyword(.if) else {
            throw .declaration(failedDeclaration(reporting: ErrorCode.missingStaticIf))
        }

        // Keep the items of each branch as they are read, for a `static if` that fails after them.
        var itemsRead: [FileItem] = []
        do throws(ParseFailure) {
            return .staticIf(try parseStaticIf { parser throws(ParseFailure) in
                try parser.parseFileBranch(recordingIn: &itemsRead)
            })
        } catch {
            parseRemainingFileBranches(recordingIn: &itemsRead)
            throw .staticIf(itemsRead)
        }
    }

    /// Reads the branches after an error in a file's `static if`, since the file may use what they declare. Stops at a
    /// declaration outside them, whose braces hold no branch.
    private mutating func parseRemainingFileBranches(recordingIn itemsRead: inout [FileItem]) {
        // A branch that nests too deep was reported, and is skipped whole.
        guard nesting.hasRoomForBlock else {
            return
        }

        // Read each block as a branch.
        repeat {
            recover(upTo: [.lbrace], orBefore: [.func, .deinit, .struct, .enum])
        } while current.isPunct(.lbrace) && (try? parseFileBranch(recordingIn: &itemsRead)) != nil
    }

    /// `'{' item* '}'`: a branch of a `static if` at a file's top level, a level deeper than the items around it. Adds
    /// its items to `itemsRead` too, whether or not the branch ends as it should.
    private mutating func parseFileBranch(
        recordingIn itemsRead: inout [FileItem],
    ) throws(ParseFailure) -> [FileItem] {
        try parseNested { parser throws(ParseFailure) in
            // Read the items between the braces.
            try parser.expectOpeningBrace(holdsDeclarations: true)
            let items = parser.parseFileItems()
            itemsRead += items

            // The branch ends with its closing brace.
            try parser.expect(.rbrace, else: ErrorCode.unclosedBlock)
            return items
        }
    }

    /// A function, `deinit` or type declaration, where one of `keywords` should begin it.
    mutating func parseDeclaration(
        beganBy keywords: consuming DeclarationKeywords,
    ) throws(DeclarationFailure) -> Declaration {
        // Include any modifiers in the declaration's location.
        let start = current.location
        let (modifiers, language) = try parseFuncModifiers()

        // The opening keyword determines which parts to parse.
        let kind: DeclarationKind = switch current.kind {
        case .keyword(.func):
            .function(try parseFunction(modifiers: consume modifiers, language: consume language))
        case .keyword(.deinit):
            .deinitializer(try parseDeinit(modifiers: consume modifiers))
        case .keyword(.struct):
            .structure(try parseStruct())
        case .keyword(.enum):
            .enumeration(try parseEnum())
        default:
            throw failedDeclaration { [keywords = copy keywords] in
                ErrorCode.missingDeclaration(keywords: keywords, found: $0)
            }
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

        if let last = modifiers.last, !current.takesModifiers {
            if last.kind == .extern {
                _ = fail(ErrorCode.missingExternFunc)
                throw failedExternalDeclaration()
            }
            throw failedDeclaration { ErrorCode.missingFuncAfterModifier(modifier: last.kind.rawValue, found: $0) }
        }
        return (consume modifiers, consume language)
    }

    /// Parses a `deinit`, which is only its keyword and a body. Reports each part that only a function has, and goes on
    /// to the body, so its errors are reported too.
    private mutating func parseDeinit(
        modifiers: consuming [FuncModifier]
    ) throws(DeclarationFailure) -> DeinitDecl {
        // Refuse what a function may have around its keyword.
        for modifier in copy modifiers {
            reportError(.deinitModifier(modifier: modifier.kind.rawValue), at: modifier.location)
        }
        let keyword = advance().location

        // The body is all that is left.
        do throws(ParseFailure) {
            try rejectDeinitParameters()
            rejectDeinitResult()
            return DeinitDecl(keyword: keyword, body: try parseFunctionBody())
        } catch {
            throw DeclarationFailure(declaration: FailedDecl(identifier: nil, kind: .deinitializer))
        }
    }

    /// Reports a parameter list after `deinit`, and skips it with all it holds. One that nothing closes fails the
    /// declaration, since nothing then says where the body begins.
    private mutating func rejectDeinitParameters() throws(ParseFailure) {
        // A `deinit` without one is as it should be.
        guard current.isPunct(.lparen) else {
            return
        }

        // Skip the list up to its `)`.
        let start = advance().location
        guard let closing = closingParentheses[position] else {
            reportError(.deinitParameters, at: start)
            throw ParseFailure()
        }
        advance(past: closing)
        reportError(.deinitParameters, at: location(from: start))
    }

    /// Reports a result type after `deinit`. One that doesn't parse has an error of its own.
    private mutating func rejectDeinitResult() {
        // A `deinit` without one is as it should be.
        guard current.isPunct(.arrow) else {
            return
        }

        // Read the type, or skip what stands in its place.
        let start = advance().location
        do throws(ParseFailure) {
            _ = try parseType()
            reportError(.deinitResult, at: location(from: start))
        } catch {
            recover(upTo: [.lbrace])
        }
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
            try? parseFunctionBody()
        } else {
            nil
        }
        return try header.declaration(implementation: body.map(FunctionImplementation.body))
    }

    /// Reads the parenthesized language after `extern`.
    private mutating func parseExternLanguage() throws(DeclarationFailure) -> Identifier {
        do throws(ParseFailure) {
            try expect(.lparen, else: ErrorCode.missingExternLanguage)
            let language = try expectIdentifier(else: ErrorCode.missingExternLanguage)
            try expect(.rparen, else: ErrorCode.missingExternLanguage)
            return consume language
        } catch {
            throw failedExternalDeclaration()
        }
    }

    /// Skips the signature after a malformed `extern`, and gives the failure of an external function without a name.
    private mutating func failedExternalDeclaration() -> DeclarationFailure {
        skipHeader()
        return DeclarationFailure(declaration: FailedDecl(identifier: nil, kind: .externalFunction))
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

    /// Reads the name, parameter list and optional return type, going on past a parameter that fails.
    private mutating func parseFunctionHeader(modifiers: consuming [FuncModifier]) -> FunctionHeader {
        var header = FunctionHeader(modifiers: modifiers)
        do throws(ParseFailure) {
            header.name = try expectIdentifier(else: ErrorCode.missingFunctionName)
            try expect(.lparen, else: ErrorCode.missingParameterList)
            header.parameters = try parseParametersOrFields(ifUnclosed: ErrorCode.unclosedParameters) {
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
        let keyword = position
        advance()
        let header = parseStructHeader()

        // A struct may leave its body out. A body that fails is reported, and kept as none.
        let members: [Declaration]? = if current.isPunct(.lbrace) || isTypeWithoutBrace(at: keyword) {
            try? parseStructBody()
        } else {
            []
        }

        // A struct with any part that failed keeps only its name.
        guard let name = header.name,
              let fields = header.fields,
              let conformances = header.conformances,
              let members else {
            throw DeclarationFailure(declaration: FailedDecl(identifier: header.name, kind: .type))
        }
        return StructDecl(
            identifier: name,
            fields: fields,
            conformances: conformances,
            members: consume members,
        )
    }

    /// Reads a struct's header, up to its body. An error outside a field skips the rest of the header, up to the `{`
    /// of a body.
    private mutating func parseStructHeader() -> StructHeader {
        var header = StructHeader()
        do throws(ParseFailure) {
            // A struct may leave its fields out, and lists protocols only where a `:` follows them.
            header.name = try expectIdentifier(else: ErrorCode.missingStructName)
            header.fields = consume(.lparen) ? try parseFields() : []
            header.conformances = try parseConformances()
        } catch {
            skipHeader()
        }
        return header
    }

    /// After the `(` of a struct's header: its fields and the `)`, or nil where a field failed.
    private mutating func parseFields() throws(ParseFailure) -> [FieldDecl]? {
        try parseParametersOrFields(ifUnclosed: ErrorCode.unclosedFields) { parser throws(ParseFailure) in
            try parser.parseField()
        }
    }

    /// `(':' conformance (',' conformance)*)?`: the protocols that a type's header lists, none where it has no `:`.
    mutating func parseConformances() throws(ParseFailure) -> [Conformance] {
        // The `:` comes after a struct's fields, or after an enum's name.
        guard consume(.colon) else {
            return []
        }

        // No bracket closes the list, so a comma always has a protocol after it.
        var conformances: [Conformance] = []
        repeat {
            conformances.append(try parseConformance())
        } while consume(.comma)
        return conformances
    }

    /// `'~'? type`.
    private mutating func parseConformance() throws(ParseFailure) -> Conformance {
        let start = current.location
        let isOptOut = consume(.tilde)
        let type = try parseType()
        return Conformance(isOptOut: isOptOut, type: consume type, location: location(from: start))
    }

    /// At the `{` of a struct's body, or where it is missing: `'{' declarations '}'`, the body and its members.
    private mutating func parseStructBody() throws(ParseFailure) -> [Declaration] {
        try parseNested(.typeBody) { parser throws(ParseFailure) in
            try parser.expectOpeningBrace(holdsDeclarations: true)
            var members = parser.parseDeclarations()
            while parser.skipEarlyTypeEnd() {
                members += parser.parseDeclarations()
            }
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
    /// Whether a declaration's modifiers may come before the token, those that a `deinit` refuses included.
    var takesModifiers: Bool { isKeyword(.func) || isKeyword(.deinit) }
}

/// What the parser read of a struct's header, each part nil where it failed or an error before it hid it.
private struct StructHeader {
    var name: Identifier?
    var fields: [FieldDecl]?
    var conformances: [Conformance]?
}

/// What the parser read of a function's header, from its modifiers to its result type.
private struct FunctionHeader: ~Copyable {
    var modifiers: [FuncModifier] = []
    var name: Identifier?
    /// The parameters, or nil where the list or any parameter in it failed.
    var parameters: [Param]?
    var result: TypeExpr?
    /// Whether the parser read the header to its end, rather than skipping the rest of it after an error.
    var readToEnd = false

    /// The function that the header declares with `implementation`, which is nil where its body failed. A function with
    /// any part that failed keeps only its name.
    consuming func declaration(
        implementation: consuming FunctionImplementation?
    ) throws(DeclarationFailure) -> FuncDecl {
        guard readToEnd, let name, let parameters, let implementation = copy implementation else {
            let kind: FailedDecl.Kind = if case .external? = implementation {
                .externalFunction
            } else {
                .function
            }
            throw DeclarationFailure(declaration: FailedDecl(identifier: name, kind: kind))
        }

        return FuncDecl(
            modifiers: modifiers,
            identifier: name,
            parameters: parameters,
            result: result,
            implementation: consume implementation,
        )
    }
}
