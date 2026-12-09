internal import RayoDiagnostics
internal import RayoSource

/// Parses a file's items, the `static if`s among them, and declarations: functions with their parameters, and structs
/// with their fields and members.
extension Parser {
    mutating func parseFile() -> SourceFile {
        var items: [FileItem] = []
        while true {
            // Parse items up to the end of the file or a `}` that closes no block.
            items += parseFileItems()
            // The items run to the end of the file.
            if atEnd { return SourceFile(items: items, source: bytes, tokens: tokens) }

            // A `}` that closes no block ends the sequence early; it is reported, and the items go on after it.
            report(.unmatchedBrace)
            advance()
        }
    }

    /// Parses a file's items, one to a line, up to the end of the file or a `}`.
    private mutating func parseFileItems() -> [FileItem] {
        parseLines(ifUnended: ErrorCode.unendedDeclaration) { parser throws(DeclarationFailure) in
            try parser.parseFileItem()
        } ifFailed: { failure, range in
            Self.failedDeclaration(failure, covering: range).map(FileItem.declaration)
        }
    }

    /// Parses declarations, one to a line, up to the end of the file or a `}`.
    private mutating func parseDeclarations() -> [Declaration] {
        parseLines(ifUnended: ErrorCode.unendedDeclaration) { parser throws(DeclarationFailure) in
            try parser.parseDeclaration()
        } ifFailed: { failure, range in
            Self.failedDeclaration(failure, covering: range)
        }
    }

    /// The declaration kept in place of one that failed as `failure`, covering `range`: what the parser read of it, or
    /// nil where text that began no declaration keeps nothing.
    private static func failedDeclaration(_ failure: DeclarationFailure, covering range: SourceRange) -> Declaration? {
        failure.parts.map {
            .failed(FailedDecl(name: failure.name, nameRange: failure.nameRange, parts: $0, range: range))
        }
    }

    /// `'static' 'if' …`, whose branches hold a file's items, or a declaration. A `static` followed by `func` begins
    /// a function, which checking reports outside a type's body.
    private mutating func parseFileItem() throws(DeclarationFailure) -> FileItem {
        guard current.isKeyword(.static), !peek().isKeyword(.func) else { return .declaration(try parseDeclaration()) }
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

    /// `modifier* 'func' …`, `'law' 'func' …`, `'extern' …` or `'struct' …`.
    private mutating func parseDeclaration() throws(DeclarationFailure) -> Declaration {
        // Modifiers begin a function, so a `func` must follow them.
        let modifiers = parseFuncModifiers()
        if let last = modifiers.last, !current.isKeyword(.func) {
            throw failedDeclaration { ErrorCode.missingFuncAfterModifier(modifier: last.kind.rawValue, found: $0) }
        }

        return if consume(.func) {
            // A `func` is followed by a function's name, parameters, result and body.
            .function(try parseFunction(modifiers: modifiers))
        } else if current.kind == .identifier(Self.lawWord), peek().isKeyword(.func) {
            // `law` is a word of its own only before `func`, so a program may still name a value `law`. A modifier
            // before it has already been reported as wanting a `func` next, since a law is no type's member.
            .function(try parseLaw())
        } else if consume(.extern) {
            // An `extern` is followed by a function's language, then its `func`, name, parameters and result.
            .externFunction(try parseExternFunction())
        } else if consume(.struct) {
            // A `struct` is followed by a struct's name, its header of fields, and its body.
            .structure(try parseStruct())
        } else {
            // Any other token begins no declaration.
            throw failedDeclaration(reporting: ErrorCode.missingDeclaration)
        }
    }

    /// Reports `error` at the current token, and gives the failure of a declaration that kept nothing.
    private mutating func failedDeclaration(reporting error: ErrorCase) -> DeclarationFailure {
        _ = fail(error)
        return DeclarationFailure()
    }

    /// The modifiers before a function's `func`, such as `static`, in source order. A modifier written again is
    /// reported, and kept once.
    private mutating func parseFuncModifiers() -> [FuncModifier] {
        var modifiers: [FuncModifier] = []
        while case .keyword(let keyword) = current.kind, let kind = FuncModifier.Kind(rawValue: keyword.rawValue) {
            let modifier = FuncModifier(kind: kind, range: advance().range)
            if modifiers.contains(where: { $0.kind == modifier.kind }) {
                report(.repeatedModifier(modifier: modifier.kind.rawValue), at: modifier.range)
            } else {
                modifiers.append(modifier)
            }
        }
        return modifiers
    }

    /// After the `func`: `identifier '(' parameters ')' ('->' type)? block`, of a function written with `modifiers`. A
    /// function whose header fails still has its body parsed, where a `{` comes next, and throws what it read.
    private mutating func parseFunction(modifiers: [FuncModifier]) throws(DeclarationFailure) -> FuncDecl {
        let header = parseFunctionHeader(modifiers: modifiers)

        // After a header whose rest was skipped, only a `{` begins the body. A body that fails is reported, and kept
        // as none.
        let body: Block? = if header.readToEnd || current.isPunct(.lbrace) { try? parseBlock() } else { nil }

        guard let function = header.declaration(body: body) else { throw header.failure(body: body) }
        return function
    }

    /// The word that marks a function as a law, before its `func`.
    static let lawWord = "law"

    /// At `law`, before its `func`: a function as `parseFunction` reads it, marked as a law.
    private mutating func parseLaw() throws(DeclarationFailure) -> FuncDecl {
        _ = advance()
        _ = advance()
        var law = try parseFunction(modifiers: [])
        law.isLaw = true
        return law
    }

    /// After the `extern`: `'(' identifier ')' 'func' identifier '(' parameters ')' ('->' type)?`. A body after the
    /// header is reported, and the function is kept without it.
    private mutating func parseExternFunction() throws(DeclarationFailure) -> ExternFuncDecl {
        // A language that fails leaves the rest of the header skipped, with no name read.
        guard let language = parseExternLanguage() else {
            skipHeader()
            throw DeclarationFailure(parts: .externFunction(parameters: [], result: nil))
        }
        let header = parseFunctionHeader(modifiers: [])

        // Code in the function's language defines it, so a body is reported, and parsed for its own errors.
        if current.isPunct(.lbrace) {
            let start = current.range
            _ = try? parseBlock()
            report(.externFunctionBody, at: range(from: start))
        }

        guard let function = header.externDeclaration(language: language) else { throw header.externFailure() }
        return function
    }

    /// `'(' identifier ')' 'func'`: an `extern` function's language, and the `func` after it. Returns the language, or
    /// nil after reporting what failed.
    private mutating func parseExternLanguage() -> (text: String, range: SourceRange)? {
        do throws(ParseFailure) {
            try expect(.lparen, else: ErrorCode.missingExternLanguage)
            let language = try expectIdentifier(else: ErrorCode.missingExternLanguage)
            try expect(.rparen, else: ErrorCode.missingExternLanguage)
            guard consume(.func) else { throw fail(ErrorCode.missingExternFunc) }
            return language
        } catch {
            return nil
        }
    }

    /// Reads a function's header, up to its body. A parameter that fails is kept as a failed one, and any other error
    /// skips the rest of the header, up to the `{` of a body.
    private mutating func parseFunctionHeader(modifiers: [FuncModifier]) -> FunctionHeader {
        var header = FunctionHeader(modifiers: modifiers)
        do throws(ParseFailure) {
            header.name = try expectIdentifier(else: ErrorCode.missingFunctionName)
            try expect(.lparen, else: ErrorCode.missingParameterList)
            try parseHeaderList(into: &header.parameters, ifUnclosed: ErrorCode.unclosedParameters) {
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
        let start = current.range
        let writtenLabel = parseWrittenLabel()
        let (name, nameRange) = try expectIdentifier(else: ErrorCode.missingParameterName)
        // Every parameter has a type.
        guard consume(.colon) else { throw fail(ErrorCode.missingParameterType) }
        let convention = parseConvention()
        let type = try parseType()
        let defaultValue = consume(.assign) ? try parseExpression() : nil

        // Without a written label, the name is the label, and a label of `_` leaves the parameter unlabeled.
        let labelSpelling = writtenLabel ?? name
        let label = labelSpelling == "_" ? nil : labelSpelling
        return Param(
            label: label, name: name, nameRange: nameRange, convention: convention,
            type: type, defaultValue: defaultValue, range: range(from: start),
        )
    }

    /// Parses the label written before a parameter's name, `_` included, when one is. `self` is reported, and kept as
    /// the label.
    private mutating func parseWrittenLabel() -> String? {
        // Anything but a word with a name after it is no label.
        guard let spelling = current.labelSpelling, case .identifier = peek().kind else { return nil }
        reportSelfLabel()
        advance()
        return spelling
    }

    /// `&` or `mutable &`, before a parameter's type, when one is written.
    private mutating func parseConvention() -> ParamConvention? {
        if consume(.ampersand) { return .borrowed }
        // A `mutable` without a `&` after it is left to be reported where a type is expected.
        if current.isKeyword(.mutable), peek().isPunct(.ampersand) {
            advance()
            advance()
            return .mutable
        }
        // Any other token starts the type.
        return nil
    }

    /// After the `struct`: `identifier ('(' fields ')')? ('{' declarations '}')?`. A struct whose header fails still
    /// has its body parsed, where a `{` comes next, and throws what it read.
    private mutating func parseStruct() throws(DeclarationFailure) -> StructDecl {
        let header = parseStructHeader()

        // A struct may leave its body out. A body that fails is reported, and kept as none.
        let members: [Declaration]? = if current.isPunct(.lbrace) { try? parseStructBody() } else { [] }

        guard let structure = header.declaration(members: members) else { throw header.failure(members: members) }
        return structure
    }

    /// Reads a struct's header, up to its body. A field that fails is kept as a failed one, and any other error skips
    /// the rest of the header, up to the `{` of a body.
    private mutating func parseStructHeader() -> StructHeader {
        var header = StructHeader()
        do throws(ParseFailure) {
            header.name = try expectIdentifier(else: ErrorCode.missingStructName)
            // A struct may leave its fields out.
            if consume(.lparen) {
                try parseHeaderList(into: &header.fields, ifUnclosed: ErrorCode.unclosedFields) {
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
        try parseNested(.structBody) { parser throws(ParseFailure) in
            parser.advance()
            let members = parser.parseDeclarations()
            try parser.expect(.rbrace, else: ErrorCode.unclosedStructBody)
            return members
        }
    }

    /// `('var' | 'let') identifier (':' type)? ('=' expression)?`.
    private mutating func parseField() throws(ParseFailure) -> FieldDecl {
        // Read the field's parts in order; a type or default value left out reads as nil.
        let kind = try parseFieldKind()
        let (name, nameRange) = try expectIdentifier(else: ErrorCode.missingFieldName)
        let type = consume(.colon) ? try parseType() : nil
        let defaultValue = consume(.assign) ? try parseExpression() : nil

        return FieldDecl(kind: kind, name: name, nameRange: nameRange, type: type, defaultValue: defaultValue)
    }

    /// `'var'` or `'let'`, which begins a field.
    private mutating func parseFieldKind() throws(ParseFailure) -> BindingKind {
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

/// What the parser read of a function's header, from its modifiers to its result type.
private struct FunctionHeader {
    var modifiers: [FuncModifier] = []
    var name: (text: String, range: SourceRange)?
    var parameters: [HeaderItem<Param>] = []
    var result: TypeExpr?
    /// Whether the parser read the header to its end, rather than skipping the rest of it after an error.
    var readToEnd = false

    /// The function that the header and `body` declare, or nil where any part of either failed.
    func declaration(body: Block?) -> FuncDecl? {
        guard readToEnd, let name, let body, let parameters = parameters.allParsed() else { return nil }
        return FuncDecl(modifiers: modifiers, name: name.text, nameRange: name.range, parameters: parameters,
                        result: result, body: body)
    }

    /// The failure of a function whose header or `body` failed, with what the parser read of them.
    func failure(body: Block?) -> DeclarationFailure {
        let parts = FailedDeclParts.function(parameters: parameters, result: result, body: body)
        return DeclarationFailure(parts: parts, name: name?.text, nameRange: name?.range)
    }

    /// The `extern` function in `language` that the header declares, or nil where any part of it failed.
    func externDeclaration(language: (text: String, range: SourceRange)) -> ExternFuncDecl? {
        guard readToEnd, let name, let parameters = parameters.allParsed() else { return nil }
        return ExternFuncDecl(language: language.text, languageRange: language.range, name: name.text,
                              nameRange: name.range, parameters: parameters, result: result)
    }

    /// The failure of an `extern` function whose header failed, with what the parser read of it.
    func externFailure() -> DeclarationFailure {
        let parts = FailedDeclParts.externFunction(parameters: parameters, result: result)
        return DeclarationFailure(parts: parts, name: name?.text, nameRange: name?.range)
    }
}

/// What the parser read of a struct's header: its name and its fields.
private struct StructHeader {
    var name: (text: String, range: SourceRange)?
    var fields: [HeaderItem<FieldDecl>] = []
    /// Whether the parser read the header to its end, rather than skipping the rest of it after an error.
    var readToEnd = false

    /// The struct that the header and `members` declare, or nil where any part of either failed.
    func declaration(members: [Declaration]?) -> StructDecl? {
        guard readToEnd, let name, let members, let fields = fields.allParsed() else { return nil }
        return StructDecl(name: name.text, nameRange: name.range, fields: fields, members: members)
    }

    /// The failure of a struct whose header or body failed, with what the parser read of them.
    func failure(members: [Declaration]?) -> DeclarationFailure {
        let parts = FailedDeclParts.structure(fields: fields, members: members ?? [])
        return DeclarationFailure(parts: parts, name: name?.text, nameRange: name?.range)
    }
}

private extension Array {
    /// The items of a header's list, or nil where any of them failed.
    func allParsed<Item>() -> [Item]? where Element == HeaderItem<Item> {
        var parsed: [Item] = []
        for element in self {
            guard case .parsed(let item) = element else { return nil }
            parsed.append(item)
        }
        return parsed
    }
}
