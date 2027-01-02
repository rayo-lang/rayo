internal import RayoDiagnostics
internal import RayoSource

/// Parses a file's items, the `static if`s among them, and declarations: functions and initializers with their
/// parameters, `deinit`s, and structs with their fields and members.
extension Parser {
    /// Reads the file's items in source order, up to its end or a `}` that closes nothing, which is reported.
    mutating func parseWholeFile() -> [FileItem] {
        // Read each item.
        let items = parseFileItems()

        // Only a `}` ends the items before the file does.
        if !reachedEof {
            reportError(.unmatchedBrace)
        }
        return items
    }

    /// Parses a file's items, one to a line, up to the end of the file or a `}`.
    private mutating func parseFileItems() -> [FileItem] {
        parseLines(ifUnended: ErrorCode.unendedDeclaration) { parser throws(FileItemFailure) in
            try parser.parseFileItem()
        } ifRunsOn: { item, location in
            item.failed(covering: location)
        } ifFailed: { failure, location in
            switch failure {
            case .declaration(let failed):
                Self.failedDeclaration(failed, covering: location).map(FileItem.declaration)
            case .staticIf(let items):
                .failedStaticIf(items)
            }
        }
    }

    /// Parses the members of a type or an extension, one to a line, each of which one of `keywords` should begin, up to
    /// the end of the file or a `}`.
    mutating func parseMembers(beganBy keywords: consuming DeclarationKeywords) -> [Declaration] {
        parseLines(ifUnended: ErrorCode.unendedDeclaration) { [keywords] parser throws(DeclarationFailure) in
            try parser.parseDeclaration(beganBy: keywords)
        } ifRunsOn: { declaration, location in
            declaration.failed(covering: location)
        } ifFailed: { failure, location in
            Self.failedDeclaration(failure, covering: location)
        }
    }

    /// The declaration to keep in place of the source at `location`, where the parser recognized one before the error.
    static func failedDeclaration(
        _ failure: borrowing DeclarationFailure,
        covering location: consuming SourceLocation,
    ) -> Declaration? {
        failure.declaration.map { Declaration(kind: $0, location: location) }
    }

    /// A top-level `static` can introduce a conditional or modify a function. It is an error on an `init` or a
    /// `deinit`.
    private mutating func parseFileItem() throws(FileItemFailure) -> FileItem {
        // Where no `static if` starts, the item is a declaration.
        guard current.isKeyword(.static), peek().isKeyword(.if) else {
            return try parseFileDeclaration()
        }
        advance()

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

    /// A declaration at a file's top level, as an item.
    private mutating func parseFileDeclaration() throws(FileItemFailure) -> FileItem {
        do throws(DeclarationFailure) {
            return .declaration(try parseDeclaration(beganBy: .inFile))
        } catch {
            throw .declaration(error)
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
            recover(upTo: [.lbrace], orBefore: [.func, .`init`, .deinit, .struct, .enum, .extension])
        } while current.isPunct(.lbrace) && (try? parseFileBranch(recordingIn: &itemsRead)) != nil
    }

    /// `'{' item* '}'`: a branch of a `static if` at a file's top level, a level deeper than the items around it. Adds
    /// its items to `itemsRead` too.
    private mutating func parseFileBranch(
        recordingIn itemsRead: inout [FileItem],
    ) throws(ParseFailure) -> [FileItem] {
        try parseNested { parser throws(ParseFailure) in
            // Read the items between the braces.
            try parser.expect(.lbrace, else: ErrorCode.missingBlock)
            let items = parser.parseFileItems()
            itemsRead += items

            // The branch ends with its closing brace.
            try parser.expect(.rbrace, else: ErrorCode.unclosedBlock)
            return items
        }
    }

    /// A function, initializer, `deinit`, type or extension declaration, where one of `keywords` should begin it.
    mutating func parseDeclaration(
        beganBy keywords: consuming DeclarationKeywords,
    ) throws(DeclarationFailure) -> Declaration {
        // A field or a case can't stand here, so that is the one error of its line, whatever comes before its keyword.
        if tokenAfterWords.beginsParts {
            let isExtensionCase = keywords == .inExtension && tokenAfterWords.isKeyword(.case)
            throw misplacedParts { [keywords = copy keywords] in
                isExtensionCase ? .extensionCase : .missingDeclaration(keywords: keywords, found: $0)
            }
        }

        // Include any modifiers in the declaration's location.
        let start = current.location
        let (modifiers, language) = try parseFuncModifiers(beganBy: keywords)

        // The opening keyword determines which parts to parse.
        let kind: DeclarationKind = switch current.kind {
        case .keyword(.func):
            .function(try parseFunction(modifiers: consume modifiers, language: consume language))
        case .keyword(.`init`):
            .initializer(try parseInitializer(modifiers: consume modifiers))
        case .keyword(.deinit):
            .deinitializer(try parseDeinit(modifiers: consume modifiers))
        case .keyword(.struct):
            .structure(try parseStruct())
        case .keyword(.enum):
            .enumeration(try parseEnum())
        case .keyword(.extension):
            .extension(try parseExtension())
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

    /// Goes on to the `var`, `let` or `case` of a line that can't stand here, and reports `error` at it. Gives the
    /// failure that keeps the name of each field or case in the line.
    private mutating func misplacedParts(reporting error: borrowing ErrorCase) -> DeclarationFailure {
        // Report the keyword.
        advance(past: indexAfterWords - 1)
        _ = fail(error)

        // Keep the names after it.
        let areCases = advance().isKeyword(.case)
        let names = parsePartNames(ofCases: areCases)
        let failed = FailedDecl(identifiers: names, kind: areCases ? .misplacedCases : .misplacedFields)
        return DeclarationFailure(declaration: .failed(failed))
    }

    /// Reads the names in a line of fields, or of cases where `areCases` says so, up to the line's end.
    private mutating func parsePartNames(ofCases areCases: borrowing Bool) -> [Identifier] {
        var names: [Identifier] = []
        var followsPattern = true
        repeat {
            // A field begins with its pattern, right after the keyword or after a comma outside brackets. Once a field
            // has a type or a value, a comma may also be between the type arguments in it. There, only a `:` or a `=`
            // shows that the names before it are a field's.
            let found = parsePatternNames()
            if followsPattern || current.isPunct(.colon) || current.isPunct(.assign) {
                names += found
            }

            // Go on to the next one. A case has no type arguments.
            followsPattern = areCases || followsPattern && current.isPunct(.comma)
            recover(upTo: [.comma])
        } while consume(.comma)
        return names
    }

    /// Reads the name, or those of the tuple pattern, at the current token, none where neither is there.
    private mutating func parsePatternNames() -> [Identifier] {
        // A name is a token, and a tuple pattern goes up to its `)`.
        let start = position
        if case .identifier = current.kind {
            advance()
        } else if current.isPunct(.lparen), let closer = closers[position] {
            advance(past: closer)
        }

        // Each name in a pattern is one that it declares.
        var names: [Identifier] = []
        for index in start..<position {
            if case .identifier(let text) = file.tokens[index].kind {
                names.append(Identifier(text: text, location: file.tokens[index].location))
            }
        }
        return names
    }

    /// Reads the modifiers of a function in source order, and keeps the first occurrence of each. Reports any other
    /// word before the declaration, which one of `keywords` should begin, and each modifier before a declaration that
    /// takes none, an enum's `case` among them, and keeps none of them, so the declaration still parses.
    mutating func parseFuncModifiers(
        beganBy keywords: borrowing DeclarationKeywords,
    ) throws(DeclarationFailure) -> ([FuncModifier], Identifier?) {
        // Read each word up to the declaration's keyword.
        let first = position
        let declarationFollows = tokenAfterWords.isDeclarationOrCaseKeyword
        var modifiers: [FuncModifier] = []
        var language: Identifier?
        while true {
            // A word that isn't a modifier the parser reads is skipped where a declaration follows it.
            guard let kind = current.functionModifier else {
                guard declarationFollows, current.isUnreadWord else {
                    break
                }
                _ = fail { [keywords = copy keywords] in ErrorCode.missingDeclaration(keywords: keywords, found: $0) }
                advance()
                continue
            }

            // An `extern` without its language was reported, and is no modifier.
            let start = advance().location
            let argument = kind == .extern ? try parseExternLanguage() : nil
            if kind == .extern, argument == nil {
                continue
            }

            // Keep the modifier unless it repeats one.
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

        // Only a function takes them, and an `init` and a `deinit` refuse them in their own words.
        guard let last = modifiers.last, !current.takesModifiers else {
            return (consume modifiers, consume language)
        }
        switch last.kind {
        case .extern:
            _ = fail(ErrorCode.missingExternFunc)
        // In a file, a `static` may begin a `static if` too, where no other word comes with it.
        case .static where keywords == .inFile && position == first + 1:
            _ = fail(ErrorCode.missingStaticIf)
        case .static,
            .mutating,
            .consuming:
            _ = fail { ErrorCode.missingFuncAfterModifier(modifier: last.kind.rawValue, found: $0) }
        }

        // Any other declaration parses without them.
        guard current.isDeclarationOrCaseKeyword else {
            throw last.kind == .extern ? failedExternalDeclaration() : DeclarationFailure()
        }
        return ([], nil)
    }

    /// The first token from the current one on that can't stand for a modifier, as any name and any modifier can. It is
    /// the keyword of a declaration where the source is right.
    var tokenAfterWords: Token { file.tokens[indexAfterWords] }

    /// The index of `tokenAfterWords`.
    private var indexAfterWords: Int {
        let tokens = file.tokens.span
        return min(tokens.indexAfterWords(from: position, where: \.isWord), tokens.count - 1)
    }

    /// Parses an `init`, which has parameters and a body. Reports each other part that a function may have, and goes on
    /// to the body, so its errors are reported too.
    private mutating func parseInitializer(
        modifiers: consuming [FuncModifier]
    ) throws(DeclarationFailure) -> InitDecl {
        // Refuse what a function may have before its keyword.
        for modifier in copy modifiers {
            reportError(.initModifier(modifier: modifier.kind.rawValue), at: modifier.location)
        }
        let keyword = advance().location

        // Read the parameters, and refuse a result type after them. An error there skips the rest of the header.
        var parameters: [Param]?
        do throws(ParseFailure) {
            try expect(.lparen, else: ErrorCode.missingInitParameterList)
            let written = try parseParameters()
            try rejectResult { type, canFail in
                canFail && type.spelling == "Self" ? .unsupportedFailingInit : .initResult
            }
            parameters = written
        } catch {
            skipHeader()
        }

        // Read the body, also after a header that failed.
        let body = parameters != nil || current.isPunct(.lbrace) ? try? parseBlock() : nil
        guard let parameters, let body else {
            throw DeclarationFailure(declaration: .failed(FailedDecl(identifier: nil, kind: .initializer)))
        }
        return InitDecl(keyword: keyword, parameters: parameters, body: body)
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
            try rejectResult { _, _ in .deinitResult }
            return DeinitDecl(keyword: keyword, body: try parseBlock())
        } catch {
            throw DeclarationFailure(declaration: .failed(FailedDecl(identifier: nil, kind: .deinitializer)))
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

    /// Reports a result type after a declaration that takes none, and skips it up to the body. `error` gives the error
    /// from the type, and from whether a `!` after it says that the declaration can fail. A type that doesn't parse has
    /// an error of its own, and fails the declaration where no body follows it.
    private mutating func rejectResult(
        reporting error: borrowing (_ type: TypeExpr, _ canFail: Bool) -> ErrorCode,
    ) throws(ParseFailure) {
        // A declaration without one is as it should be.
        guard current.isPunct(.arrow) else {
            return
        }

        // Read the type, and report it unless it has an error of its own.
        let start = advance().location
        let type = try? parseType()
        if let type {
            reportError(error(type, current.isPunct(.bang)), at: location(from: start))
        }

        // Go on to the body, past anything else that belongs to the result, such as the error type after a `!`.
        recover(upTo: [.lbrace])
        guard type != nil || current.isPunct(.lbrace) else {
            throw ParseFailure()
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
            try? parseBlock()
        } else {
            nil
        }
        return try header.declaration(implementation: body.map(FunctionImplementation.body))
    }

    /// Reads the parenthesized language after `extern`. One that fails gives nil where a declaration or a case that
    /// takes no `extern` follows it, and fails the external function otherwise.
    private mutating func parseExternLanguage() throws(DeclarationFailure) -> Identifier? {
        let start = position
        do throws(ParseFailure) {
            try expect(.lparen, else: ErrorCode.missingExternLanguage)
            let language = try expectIdentifier(else: ErrorCode.missingExternLanguage)
            try expect(.rparen, else: ErrorCode.missingExternLanguage)
            return consume language
        } catch {
            // Go on to the declaration, which is a function or takes no `extern`.
            skipFailedLanguage(openedAt: start)
            recover(orBefore: [.func, .`init`, .deinit, .struct, .enum, .extension, .case])
            guard current.isDeclarationOrCaseKeyword, !current.isKeyword(.func) else {
                throw failedExternalDeclaration()
            }
            return nil
        }
    }

    /// Skips what the parentheses of a malformed `extern` hold, where the token at `start` opens them. A declaration's
    /// keyword there stands in place of the language, and begins no declaration, unless a name follows it.
    private mutating func skipFailedLanguage(openedAt start: borrowing Int) {
        // Without its parentheses, an `extern` has no place for a language.
        guard file.tokens[copy start].isPunct(.lparen) else {
            return
        }

        // Go past the parentheses, or past the keyword where nothing closes them.
        if closers[start] != nil {
            leaveBrackets(openedSince: start)
        } else if position == start + 1, current.isDeclarationKeyword, !current.isKeyword(.func) {
            if case .identifier = peek().kind {
                return
            }
            advance()
        }
    }

    /// Skips what follows a malformed `extern`, up to its `func`, and gives the failure of an external function, with
    /// the name after the `func` where there is one.
    private mutating func failedExternalDeclaration() -> DeclarationFailure {
        // Go on to the function's name.
        recover(orBefore: [.func])
        var name: Identifier?
        if consume(.func), case .identifier(let text) = current.kind {
            name = Identifier(text: text, location: current.location)
        }

        // Nothing else of the function is kept.
        return DeclarationFailure(declaration: .failed(FailedDecl(identifier: name, kind: .externalFunction)))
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
            header.parameters = try parseParameters()
            header.result = consume(.arrow) ? try parseType() : nil
            header.readToEnd = true
        } catch {
            skipHeader()
        }
        return header
    }

    /// After the `(` of a parameter list: its parameters and the `)`, or nil where a parameter failed.
    private mutating func parseParameters() throws(ParseFailure) -> [Param]? {
        try parseParametersOrFields(ifUnclosed: ErrorCode.unclosedParameters) { parser throws(ParseFailure) in
            try parser.parseParameter()
        }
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

        // Without a written label, the name's word is the label, and a label of `_` leaves the parameter unlabeled.
        let labelOrUnderscore = writtenLabel ?? identifier.text.withoutBackticks
        let label = labelOrUnderscore == "_" ? nil : labelOrUnderscore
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
        guard let label = current.label, case .identifier = peek().kind else {
            return nil
        }

        advance()
        return label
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

        // A struct with any part that failed keeps only its name.
        guard let name = header.name,
              let fields = header.fields,
              let conformances = header.conformances,
              let members else {
            throw DeclarationFailure(declaration: .failed(FailedDecl(identifier: header.name, kind: .type)))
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

    /// `(':' conformance (',' conformance)*)?`: the protocols that the header of a type or an extension lists,
    /// none where it has no `:`.
    mutating func parseConformances() throws(ParseFailure) -> [Conformance] {
        // The `:` comes after a struct's fields, an enum's name, or the type that an extension names.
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

    /// At the `{` of a struct's body: `'{' declarations '}'`, the body and its members.
    private mutating func parseStructBody() throws(ParseFailure) -> [Declaration] {
        try parseNested(.typeBody) { parser throws(ParseFailure) in
            parser.advance()
            let members = parser.parseMembers(beganBy: .inType)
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

private extension FileItem {
    /// What the tree keeps of the item where it runs on past its end: its name, or the items of all its branches.
    func failed(covering location: consuming SourceLocation) -> FileItem {
        switch self {
        case .declaration(let declaration):
            .declaration(declaration.failed(covering: location))
        case .staticIf(let staticIf):
            .failedStaticIf(staticIf.branches.flatMap(\.self))
        case .failedStaticIf:
            self
        }
    }
}

extension Declaration {
    /// What the tree keeps of the declaration where it runs on past its end: its name and what it would have declared,
    /// or what an extension names and holds.
    func failed(covering location: consuming SourceLocation) -> Declaration {
        let failed: DeclarationKind = switch kind {
        case .function(let function):
            .failed(FailedDecl(identifier: identifier, kind: function.implementation.failedKind))
        case .initializer:
            .failed(FailedDecl(identifier: nil, kind: .initializer))
        case .deinitializer:
            .failed(FailedDecl(identifier: nil, kind: .deinitializer))
        case .structure,
            .enumeration:
            .failed(FailedDecl(identifier: identifier, kind: .type))
        case .extension(let parsed):
            .failedExtension(FailedExtension(type: parsed.type, members: parsed.members))
        case .failed,
            .failedExtension:
            kind
        }
        return Declaration(kind: failed, location: location)
    }
}

private extension FunctionImplementation {
    /// What a function implemented this way would have declared where it fails.
    var failedKind: FailedDecl.Kind {
        switch self {
        case .body:
            .function
        case .external:
            .externalFunction
        }
    }
}

private extension Token {
    /// Whether a declaration's modifiers may come before the token, those that an `init` or a `deinit` refuses
    /// included.
    var takesModifiers: Bool { isKeyword(.func) || isKeyword(.`init`) || isKeyword(.deinit) }

    /// Whether the token could stand for a modifier, as any name and any modifier can.
    var isWord: Bool {
        if case .identifier = kind {
            true
        } else {
            isModifier
        }
    }

    /// Whether the token could stand for a modifier, and is none that the parser reads.
    var isUnreadWord: Bool { isWord && functionModifier == nil }

    /// Whether the token is the keyword of a declaration, or of an enum's cases.
    var isDeclarationOrCaseKeyword: Bool { isDeclarationKeyword || isKeyword(.case) }

    /// Whether the token is the keyword of a line of fields or cases.
    var beginsParts: Bool { isKeyword(.var) || isKeyword(.let) || isKeyword(.case) }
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
            let kind = implementation?.failedKind ?? .function
            throw DeclarationFailure(declaration: .failed(FailedDecl(identifier: name, kind: kind)))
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
