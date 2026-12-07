import RayoCheckedProgram

/// Reads Rayo IR from the text `IRPrinter` writes, as a recursive-descent parser over its tokens.
///
/// The parser checks that every name and number the text uses is declared: each struct, function, built-in, local and
/// block, and each access. It doesn't check that the IR keeps its types, which `IRVerifier` does.
public struct IRParser: ~Copyable {
    let tokens: [IRToken]
    var position = 0
    /// The ID of each struct the text declares, by its name.
    let structIDs: [String: StructID]
    /// The ID of each function the text declares, by its name.
    let functionIDs: [String: FunctionID]
    /// The number of locals the function being read declares so far.
    var localCount = 0
    /// Each block the function being read names, and the token that names it, to check once its blocks are read.
    var blockReferences: [(block: BlockID, token: IRToken)] = []
    /// The accesses the function being read begins so far.
    var begunAccesses: Set<AccessID> = []
    /// Each access the function being read passes or ends, and the token that names it, to check once its blocks are
    /// read.
    var accessReferences: [(access: AccessID, token: IRToken)] = []

    /// Starts at the first of `tokens`, with the structs and functions they declare at the top level numbered in
    /// order.
    private init(_ tokens: [IRToken]) throws(IRTextError) {
        self.tokens = tokens
        let (structNames, functionNames) = try Self.declaredNames(in: tokens)
        let structs = structNames.enumerated().map { ($1, StructID(index: $0, name: $1)) }
        let functions = functionNames.enumerated().map { ($1, FunctionID(index: $0)) }
        structIDs = Dictionary(uniqueKeysWithValues: structs)
        functionIDs = Dictionary(uniqueKeysWithValues: functions)
    }

    /// The program `text` writes. Throws, at the line and column it stops at, where the text isn't Rayo IR.
    public static func program(from text: String) throws(IRTextError) -> IRProgram {
        var parser = try IRParser(IRLexer.tokens(of: text))
        return try parser.program()
    }

    /// The names of the structs and the functions `tokens` declare outside every brace, each in the order of its
    /// declaration. Throws at a name declared twice.
    private static func declaredNames(
        in tokens: [IRToken],
    ) throws(IRTextError) -> (structs: [String], functions: [String]) {
        var structs: [String] = []
        var functions: [String] = []
        var depth = 0
        for (index, token) in tokens.enumerated() {
            let next = tokens[min(index + 1, tokens.count - 1)]
            switch (token.kind, next.kind) {
            case (.symbol("{"), _):
                depth += 1
            case (.symbol("}"), _):
                depth -= 1
            // A struct's declaration names it after `struct`, outside every brace.
            case (.word("struct"), .word(let name)) where depth == 0:
                guard !structs.contains(name) else { throw IRTextError(at: next, "struct '\(name)' is declared twice") }
                structs.append(name)
            // A function's declaration names it after `func`, a C function's included, or after `init` for a struct's
            // primary initializer.
            case (.word("func"), .string(let name)) where depth == 0,
                 (.word("init"), .string(let name)) where depth == 0:
                guard !functions.contains(name) else {
                    throw IRTextError(at: next, "function \"\(name)\" is declared twice")
                }
                functions.append(name)
            default:
                break
            }
        }
        return (structs, functions)
    }

    /// Reads the structs, the function a run starts at, and the functions, in any order, up to the end of the text.
    private mutating func program() throws(IRTextError) -> IRProgram {
        var structs: [StructType] = []
        var functions = FunctionTable()
        var bodies: [FunctionID: IRBody] = [:]
        var main: FunctionID?
        while current.kind != .end {
            let token = current
            switch token.kind {
            case .word("struct"):
                structs.append(try structDeclaration())
            case .word("main") where main == nil:
                main = try mainDeclaration()
            case .word("func"):
                let (declaration, body) = try function()
                bodies[functions.declare(declaration)] = body
            case .word("init"):
                _ = functions.declare(try primaryInitializer())
            case .word("extern"):
                _ = functions.declare(try cFunction())
            case .word("main"):
                throw IRTextError(at: token, "the function a run starts at is named twice")
            default:
                throw expected("'struct', 'main', 'func', 'init' or 'extern'")
            }
        }
        return IRProgram(types: TypeTable(structs: structs), functions: functions, bodies: bodies, main: main)
    }

    /// Reads `struct Name { (var | let) field: Type ... }`.
    private mutating func structDeclaration() throws(IRTextError) -> StructType {
        try expect(word: "struct")
        let name = try word()
        try expect("{")
        var fields: [Field] = []
        while !consume("}") {
            let kind = try fieldKind()
            let fieldName = try word()
            try expect(":")
            fields.append(Field(name: fieldName, kind: kind, type: try type()))
        }
        return StructType(name: name, fields: fields)
    }

    /// Reads the `var` or `let` that begins a field.
    private mutating func fieldKind() throws(IRTextError) -> Field.Kind {
        if consume(word: "var") { return .var }
        if consume(word: "let") { return .let }
        throw expected("'var' or 'let'")
    }

    /// Reads `main "module.name"`, the function a run starts at.
    private mutating func mainDeclaration() throws(IRTextError) -> FunctionID {
        try expect(word: "main")
        return try functionReference()
    }

    /// Reads `func "module.name"(Types) -> Type`, followed by the function's body where it has one.
    private mutating func function() throws(IRTextError) -> (FunctionDeclaration, IRBody?) {
        try expect(word: "func")
        let (name, parameters) = try nameAndParameters()
        try expect("->")
        let result = try type()
        let declaration = FunctionDeclaration(name: name.name, module: name.module, parameters: parameters,
                                              result: result, kind: .written)

        // A function without a body ends at its result.
        guard current.kind == .symbol("{") else { return (declaration, nil) }
        return (declaration, try body())
    }

    /// Reads `init "module.name"(Types) -> Struct`, the primary initializer of the struct it makes, which has no body.
    private mutating func primaryInitializer() throws(IRTextError) -> FunctionDeclaration {
        try expect(word: "init")
        let (name, parameters) = try nameAndParameters()
        try expect("->")
        let id = try madeStruct()
        return FunctionDeclaration(name: name.name, module: name.module, parameters: parameters,
                                   result: .named(.structure(id)), kind: .primaryInitializer(id))
    }

    /// Reads `extern(c, "symbol") func "module.name"(Types) -> Type`, a C function, which has no body, and which calls
    /// reach by its C name, `symbol`.
    private mutating func cFunction() throws(IRTextError) -> FunctionDeclaration {
        try expect(word: "extern")
        try expect("(")
        try expect(word: "c")
        try expect(",")
        let symbol = try cSymbol()
        try expect(")")
        try expect(word: "func")
        let (name, parameters) = try nameAndParameters()
        try expect("->")
        let result = try type()
        return FunctionDeclaration(name: name.name, module: name.module, parameters: parameters, result: result,
                                   kind: .external(symbol: symbol))
    }

    /// Reads a C function's quoted symbol.
    private mutating func cSymbol() throws(IRTextError) -> String {
        guard case .string(let symbol) = current.kind else { throw expected("a C function's quoted symbol") }
        advance()
        return symbol
    }

    /// Reads the struct a primary initializer makes, which must be a struct the text declares.
    private mutating func madeStruct() throws(IRTextError) -> StructID {
        let token = current
        let type = try type()
        guard case .named(.structure(let id)) = type else {
            throw IRTextError(at: token, "\(type) isn't a struct, so no primary initializer makes it")
        }
        return id
    }

    /// Reads a function's quoted name, qualified by its module, then its parameters between parentheses.
    private mutating func nameAndParameters() throws(IRTextError) -> (
        name: (module: String, name: String), parameters: [FunctionParameter],
    ) {
        // The module's name ends at the first dot, since no module's name and no function's name holds one.
        guard case .string(let qualified) = current.kind else { throw expected("a function's quoted name") }
        guard let dot = qualified.firstIndex(of: "."), dot != qualified.startIndex else {
            throw expected("a function's name qualified by its module, such as \"main.f()\"")
        }
        advance()
        let name = (module: String(qualified[..<dot]), name: String(qualified[qualified.index(after: dot)...]))
        let parameters = try parenthesized { (parser: inout IRParser) throws(IRTextError) in try parser.parameter() }
        return (name, parameters)
    }

    /// Reads `label: Type`, with `_` for no label, and the type after `&` or `mutable &` where the parameter borrows
    /// its argument.
    mutating func parameter() throws(IRTextError) -> FunctionParameter {
        let label = try word()
        try expect(":")
        let (convention, type) = try conventionAndType()
        return FunctionParameter(label: label == "_" ? nil : label, convention: convention, type: type)
    }
}
