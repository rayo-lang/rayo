import RayoCheckedProgram
import RayoSource

extension IRParser {
    /// The type at the current token: a scalar type such as `Int` or `Bool`, `Void`, a struct the text declares,
    /// `[count of type]`, or `*type`.
    mutating func type() throws(IRTextError) -> RayoType {
        // A `[` starts an array type.
        if consume("[") {
            let count = try integer()
            try expect(word: "of")
            let element = try type()
            try expect("]")
            return .array(count: count, element: element)
        }

        // A `*` starts a pointer type.
        if consume("*") { return .pointer(try type()) }

        // Any other type is named by a word.
        let token = current
        let name = try word()
        // A name the prelude gives no type names a struct.
        guard let type = RayoType.prelude(named: name) else {
            return .named(.structure(try structID(named: name, at: token)))
        }
        return type
    }

    /// Reads a parameter's type, after the reference the parameter takes where it borrows its argument, and returns
    /// the convention the reference says, and the type.
    mutating func conventionAndType() throws(IRTextError) -> (ParameterConvention, RayoType) {
        let convention = convention()
        return (convention, try type())
    }

    /// Reads the reference before a parameter's type: `&` where the parameter borrows, `mutable &` where it borrows
    /// for change, and nothing where it owns its argument.
    private mutating func convention() -> ParameterConvention {
        if consume("&") { return .borrowed }
        // `mutable` is a word, which names a convention only where `&` follows it, and a struct otherwise.
        guard current.kind == .word("mutable"), next.kind == .symbol("&") else { return .owned }
        advance()
        advance()
        return .mutable
    }

    /// The integer type the prelude declares as `name`, or nil where it declares none.
    private static func integerType(named name: String) -> ScalarType? {
        ScalarType.named(name).flatMap { $0.isInteger ? $0 : nil }
    }

    /// The struct the text declares as `name`, which `token` holds.
    private func structID(named name: String, at token: IRToken) throws(IRTextError) -> StructID {
        guard let id = structIDs[name] else { throw IRTextError(at: token, "no type is named '\(name)'") }
        return id
    }

    /// The function the quoted name at the current token names.
    mutating func functionReference() throws(IRTextError) -> FunctionID {
        let token = current
        guard case .string(let name) = token.kind else { throw expected("a function's quoted name") }
        guard let id = functionIDs[name] else { throw IRTextError(at: token, "no function is named \"\(name)\"") }
        advance()
        return id
    }

    /// Reads the operation a computation makes its value with.
    mutating func rvalue() throws(IRTextError) -> Rvalue {
        let token = current
        let keyword = try word()
        return switch keyword {
        case "operand": .operand(try operand())
        case "call": .call(try callee(), arguments: try arguments())
        case "array": try array()
        case "fill": try filledArray()
        case "index": try index()
        default: try operation(named: keyword, at: token)
        }
    }

    /// After `array`: `of`, the element type, and the elements' operands between parentheses.
    private mutating func array() throws(IRTextError) -> Rvalue {
        try expect(word: "of")
        let element = try type()
        let elements = try parenthesized { (parser: inout IRParser) throws(IRTextError) in try parser.operand() }
        return .array(elements, of: element)
    }

    /// After `fill`: the count, `of`, and the operand whose value fills each element.
    private mutating func filledArray() throws(IRTextError) -> Rvalue {
        let count = try integer()
        try expect(word: "of")
        return .filledArray(try operand(), count: count)
    }

    /// After `index`: the index's operand, `below`, and the count of the array it indexes.
    private mutating func index() throws(IRTextError) -> Rvalue {
        let value = try operand()
        try expect(word: "below")
        return .index(value, below: try integer())
    }

    /// Reads the operands of the unary or binary operator whose name starts with `keyword`, which `token` holds, and
    /// the rest of whose name follows it.
    private mutating func operation(named keyword: String, at token: IRToken) throws(IRTextError) -> Rvalue {
        // An operator with an overflow mode names it in a second word.
        let unaryNames = IRUnaryOperator.allCases.map(IRPrinter.name(of:))
        let binaryNames = IRBinaryOperator.allCases.map(IRPrinter.name(of:))
        let takesMode = (unaryNames + binaryNames).contains { $0.hasPrefix(keyword + " ") }
        let name = takesMode ? "\(keyword) \(try word())" : keyword

        if let op = IRUnaryOperator.allCases.first(where: { IRPrinter.name(of: $0) == name }) {
            return .unary(op, try operand())
        }
        if let op = IRBinaryOperator.allCases.first(where: { IRPrinter.name(of: $0) == name }) {
            let left = try operand()
            try expect(",")
            return .binary(op, left, try operand())
        }
        throw IRTextError(at: token, "no operation is named '\(name)'")
    }

    /// Reads `builtin "name"`, a built-in of the prelude that takes scalars, `builtin name(label: Type, …)`, one that
    /// takes values of any type, or `"name"`, a function the text declares.
    private mutating func callee() throws(IRTextError) -> Callee {
        guard current.kind == .word("builtin") else { return .function(try functionReference()) }
        advance()

        // A built-in that takes values of any type has its parameters written out after its name.
        if case .word = current.kind { return .builtin(try typedBuiltin()) }

        // Any other built-in is named as a call names it, such as `Int(_: UInt8)`.
        let token = current
        guard case .string(let name) = token.kind else { throw expected("a built-in's quoted name") }
        let builtin = Builtin.scalarBuiltins.first { Callee.builtin($0).name(in: FunctionTable()) == name }
        guard let builtin else { throw IRTextError(at: token, "no built-in is named \"\(name)\"") }
        advance()
        return .builtin(builtin)
    }

    /// Reads `name(label: Type, …)`, a built-in that takes values of any type, such as `ptr(to: mutable &Int)`, and
    /// `-> Type` after it, where its parameters don't fix its result, as a cast's don't.
    private mutating func typedBuiltin() throws(IRTextError) -> Builtin {
        let token = current
        let name = try word()
        let parameters = try parenthesized { (parser: inout IRParser) throws(IRTextError) in try parser.parameter() }
        let result = consume("->") ? try type() : nil
        guard let builtin = Self.builtin(named: name, taking: parameters, giving: result) else {
            let written = FunctionDeclaration.name(name, parameters: parameters) + (result.map { " -> \($0)" } ?? "")
            throw IRTextError(at: token, "no built-in is named '\(written)'")
        }
        return builtin
    }

    /// The built-in called `name` that takes `parameters`, of those that take values of any type, or nil where none
    /// does. Its first parameter's type says which values the others take, and `result` is the result the text
    /// writes, which only a cast's needs.
    private static func builtin(
        named name: String, taking parameters: [FunctionParameter], giving result: RayoType?,
    ) -> Builtin? {
        guard let first = parameters.first else { return nil }
        let candidate: Builtin? = switch (name, first.type, result) {
        // Each form of `ptr(to:)` is lent its place, shared or for change, and none owns it.
        case (Builtin.addressName, let type, nil):
            AddressLend.allCases.first { $0.convention == first.convention }.map { .address(of: type, lent: $0) }
        case (Builtin.advancedName, .pointer(let pointee), nil): .advanced(of: pointee)
        case (Builtin.distanceName, .pointer(let pointee), nil): .distance(of: pointee)
        case (Builtin.castName, .pointer(let pointee), .pointer(let target)?): .cast(from: pointee, to: target)
        default: nil
        }
        return candidate?.parameters == parameters ? candidate : nil
    }

    /// Reads a call's arguments between parentheses, each an access, `aN`, or an operand.
    private mutating func arguments() throws(IRTextError) -> [CallArgument] {
        try parenthesized { (parser: inout IRParser) throws(IRTextError) in
            guard case .word(let word) = parser.current.kind, Self.isAccessName(word) else {
                return .operand(try parser.operand())
            }
            return .access(try parser.accessReference())
        }
    }

    /// Whether `word` names an access: `a`, then digits.
    static func isAccessName(_ word: String) -> Bool {
        word.count > 1 && word.first == "a" && word.dropFirst().allSatisfy { $0.isASCII && $0.isNumber }
    }

    /// Whether the current token starts an operand.
    var startsOperand: Bool {
        switch current.kind {
        case .integer, .symbol("-"), .word("true"), .word("false"), .word("read"), .word("move"): true
        case .word(let word): Self.integerType(named: word) != nil
        default: false
        }
    }

    /// Reads a constant, `read place @range` or `move place @range`. An integer constant is an Int, or, written after
    /// the name of another integer type, such as `UInt 4`, a value of that type.
    mutating func operand() throws(IRTextError) -> Operand {
        switch current.kind {
        case .word("true"), .word("false"): .constant(.bool(boolConstant()))
        case .integer, .symbol("-"): .constant(try integerConstant(of: .int))
        case .word("read"): try placeOperand(Operand.read)
        case .word("move"): try placeOperand(Operand.move)
        case .word(let word): try integerConstant(after: word)
        default: throw expected("an operand")
        }
    }

    /// Reads the integer constant after `word`, the name of its type, which the current token holds.
    private mutating func integerConstant(after word: String) throws(IRTextError) -> Operand {
        guard let type = Self.integerType(named: word) else { throw expected("an operand") }
        advance()
        return .constant(try integerConstant(of: type))
    }

    /// Reads `true` or `false`, which the current token holds.
    private mutating func boolConstant() -> Bool {
        let value = current.kind == .word("true")
        advance()
        return value
    }

    /// Reads a constant of `type`, an integer type, with `-` before it where it is negative.
    private mutating func integerConstant(of type: ScalarType) throws(IRTextError) -> Constant {
        let negative = consume("-")
        let token = current
        guard case .integer(let magnitude) = token.kind else { throw expected("a number") }
        advance()

        // A value the type can't hold is no constant of it.
        let value = negative ? -Int128(magnitude) : Int128(magnitude)
        guard let values = type.literalRange, values.contains(value) else {
            throw IRTextError(at: token, "\(type) can't hold \(value)")
        }
        return .integer(value, type)
    }

    /// Reads the word that says how an operand uses a place, then the place and where the source names it, and
    /// gives them to `make`.
    private mutating func placeOperand(_ make: (Place, SourceRange) -> Operand) throws(IRTextError) -> Operand {
        advance()
        let place = try place()
        return make(place, try range())
    }

    /// Reads `%N`, or `*%N` for the place at the address `%N` holds, then `.F` for each field a step leads into, `[I]`
    /// for each element at an index the text writes, and `[%L]` for each element at the index a local holds.
    mutating func place() throws(IRTextError) -> Place {
        let root: PlaceRoot = consume("*") ? .pointee(of: try localReference()) : .local(try localReference())
        var steps: [PlaceStep] = []
        while true {
            if consume(".") {
                steps.append(.field(try integer()))
            } else if consume("[") {
                steps.append(try elementStep())
            } else {
                return Place(root: root, steps: steps)
            }
        }
    }

    /// After a `[`: the index of an element, `I` or `%L`, and the `]`.
    private mutating func elementStep() throws(IRTextError) -> PlaceStep {
        let step: PlaceStep = if current.kind == .symbol("%") {
            .elementAt(try localReference())
        } else {
            .element(try integer())
        }
        try expect("]")
        return step
    }

    /// Reads `@line:column-line:column`, a range of the compiled file, or `@#file line:column-line:column`, a range of
    /// the file of that index.
    mutating func range() throws(IRTextError) -> SourceRange {
        try expect("@")
        let file = consume("#") ? SourceFileID(index: try integer()) : .compiled
        let start = try location()
        try expect("-")
        return SourceRange(start, try location(), in: file)
    }

    /// Reads `line:column`, which names no offset, so the location's is 0.
    private mutating func location() throws(IRTextError) -> SourceLocation {
        let line = try integer()
        try expect(":")
        return SourceLocation(line: line, column: try integer(), offset: 0)
    }
}
