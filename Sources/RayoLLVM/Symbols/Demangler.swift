import RayoCheckedModule

/// Reads a symbol of Rayo's scheme back into the qualified name of the function it names, as the program's text
/// writes it, such as `main.f(_: Int)` for `.Y4mainF1f0N3std3IntEE`. A name that is a keyword reads back as the word
/// alone, without the backticks that the text has around it, except in a function called `init`.
struct Demangler {
    /// What a function is declared in, or what the function that destroys a value belongs to.
    private struct Owner {
        /// The module that declares the function, or its type.
        let module: String
        /// The type, as the program's text writes it, or nil for a module's own function.
        let type: String?
    }

    /// The most back-references a reading follows one inside another, a guard beside the fence each one sets.
    private static let backReferenceDepthLimit = 64

    private let bytes: [UInt8]
    private var position = 0
    /// Where the reading must stop: the symbol's end, or, inside a back-reference, the `B` that points there, since
    /// what it points at ends before it.
    private var end: Int
    /// How many back-references the reading is inside.
    private var backReferenceDepth = 0

    private init(_ symbol: borrowing String) {
        bytes = Array(symbol.utf8)
        end = bytes.count
    }

    /// Where a back-reference's offsets count from: just after the prefix.
    private var origin: Int { Mangler.prefix.utf8.count }

    /// The qualified name of the function `symbol` names, or nil where `symbol` doesn't read as the scheme's grammar.
    static func qualifiedName(of symbol: borrowing String) -> String? {
        var demangler = Demangler(symbol)
        return demangler.function()
    }

    /// Reads the whole symbol: the prefix, the function's owner, then what the function is of it.
    private mutating func function() -> String? {
        guard skip(Mangler.prefix), let owner = owner() else {
            return nil
        }
        guard let type = owner.type else {
            return skip("F") ? namedFunction(after: "", in: owner.module, isStatic: false) : nil
        }

        // A type has one `deinit`, and one function that destroys a value of it, so a letter names either.
        if let name = destroyer() {
            return position == end ? ModuleName(owner.module).qualifying("\(type).\(name)") : nil
        }

        // Any other function is declared by the type's module, or by one that adds it to the type.
        guard let (module, typeName) = declaringModule(of: type, in: owner.module) else {
            return nil
        }

        // An initializer has parameters and no name, and any other function that is a type's member has both.
        if skip(Mangler.initializerCode) {
            return signature(of: "\(typeName).\(Mangler.initializerName)", in: module, isStatic: false)
        }
        let isStatic = skip("S")
        guard isStatic || skip("M") else {
            return nil
        }
        return namedFunction(after: "\(typeName).", in: module, isStatic: isStatic)
    }

    /// Reads the module that adds a function to `type`, a type of `typeModule`, where the symbol names one. Gives the
    /// module that declares the function, and the type as the function's qualified name writes it after that module:
    /// with its own module where another one adds to it. A symbol never names the type's own module there.
    private mutating func declaringModule(
        of type: borrowing String,
        in typeModule: borrowing String,
    ) -> (module: String, typeName: String)? {
        // The type's own module declares the function where the symbol names no other.
        guard skip(Mangler.extendingModuleCode) else {
            return (copy typeModule, copy type)
        }

        // Read the other module, and name the type's beside the type.
        guard let module = module(), module != copy typeModule else {
            return nil
        }
        return (module, ModuleName(copy typeModule).qualifying(copy type))
    }

    /// Reads the function's name and then its parameters, and gives the qualified name of the function of `module`,
    /// whose own name follows `prefix`. One called `init` keeps its backticks, which tell it from an initializer.
    private mutating func namedFunction(
        after prefix: borrowing String,
        in module: borrowing String,
        isStatic: borrowing Bool,
    ) -> String? {
        guard let name = name() else {
            return nil
        }
        let written = name == Mangler.initializerName ? "`\(name)`" : name
        return signature(of: "\(prefix)\(written)", in: module, isStatic: isStatic)
    }

    /// Reads a function's parameters up to the `E` that ends the symbol, and gives the qualified name of the function
    /// of `module` that is called `name` inside it.
    private mutating func signature(
        of name: borrowing String,
        in module: borrowing String,
        isStatic: borrowing Bool,
    ) -> String? {
        // Read each parameter.
        var parameters: [(label: String?, type: String)] = []
        while !skip("E") {
            guard let parameter = parameter() else {
                return nil
            }
            parameters.append(parameter)
        }

        // A symbol ends with its function's `E`.
        guard position == end else {
            return nil
        }

        // Join the name to the parameters.
        let full = FunctionDeclaration.name(name, parameters: parameters)
        let firstLabel = copy isStatic ? parameters.first?.label : nil
        return ModuleName(copy module).qualifying(full, staticFirstLabel: firstLabel)
    }

    /// Reads the letter that stands for a type's `deinit` or for the function that destroys a value of it, and gives
    /// that function's name.
    private mutating func destroyer() -> String? {
        if skip(Mangler.deinitializerCode) {
            Mangler.deinitializerName
        } else if skip(Mangler.destroyCode) {
            Mangler.destroyName
        } else {
            nil
        }
    }

    /// Reads a parameter: its label, how it takes its argument, and its type, spelled as `&Int` is.
    private mutating func parameter() -> (label: String?, type: String)? {
        guard let label = identifier() else {
            return nil
        }
        let convention = convention()
        guard let type = type() else {
            return nil
        }
        return (label.isEmpty ? nil : label, convention.reference + type)
    }

    /// Reads how a parameter takes its argument, from the letter before its type, or none where it owns it.
    private mutating func convention() -> ParameterConvention {
        for convention in ParameterConvention.allCases where !convention.mangledCode.isEmpty {
            if skip(convention.mangledCode) {
                return convention
            }
        }
        return .owned
    }

    /// Reads what the function is declared in: a module, which starts with its name's length, or a type.
    private mutating func owner() -> Owner? {
        if position < end, Self.isDigit(bytes[position]) {
            module().map { Owner(module: $0, type: nil) }
        } else {
            declaredType().map { Owner(module: $0.module, type: $0.spelling) }
        }
    }

    /// Reads a module: its name, or a back-reference to one.
    private mutating func module() -> String? {
        if skip("B") {
            return backReference { $0.module() }
        }
        return name()
    }

    /// Reads a type, or a back-reference to one, and spells it as the program's text does.
    private mutating func type() -> String? {
        if skip("B") {
            return backReference { $0.type() }
        }
        return declaredType()?.spelling
    }

    /// Reads a type that the symbol spells there, `N` with its module, its name and its generic arguments, and gives
    /// the module and the type as the program's text writes it, such as `[3 of Int]` for std's `Array<Int, 3>`.
    private mutating func declaredType() -> (module: String, spelling: String)? {
        guard skip("N"), let module = module(), let name = name() else {
            return nil
        }

        var arguments: [String] = []
        if skip("I") {
            while !skip("E") {
                guard let argument = argument() else {
                    return nil
                }
                arguments.append(argument)
            }
            // A list of generic arguments holds at least one.
            guard !arguments.isEmpty else {
                return nil
            }
        }
        guard skip("E") else {
            return nil
        }
        return (module, Self.spelling(of: name, in: module, arguments: arguments))
    }

    /// Reads a generic argument: a type, or a value as `K`, the number and `_`.
    private mutating func argument() -> String? {
        guard skip("K") else {
            return type()
        }
        guard let value = number(), skip("_") else {
            return nil
        }
        return "\(value)"
    }

    /// The type that `module` declares as `name`, with `arguments`, as the program's text writes it: std's array as
    /// `[3 of Int]`, its pointer as `*Int`, and any other type by its name, and its arguments where it has any. A
    /// type is written by its name alone, as its module's own code names it.
    private static func spelling(
        of name: consuming String,
        in module: borrowing String,
        arguments: borrowing [String]
    ) -> String {
        let isStd = module == ModuleName.std.description
        if isStd, name == SpelledType.arrayName, arguments.count == 2 {
            return "[\(arguments[1]) of \(arguments[0])]"
        }
        if isStd, name == SpelledType.pointerName, arguments.count == 1 {
            return "*\(arguments[0])"
        }
        return arguments.isEmpty ? name : "\(name)<\(arguments.joined(separator: ", "))>"
    }

    /// Reads the rest of a back-reference after its `B`, its offset, and then what `read` reads where the offset
    /// points, which must end before the `B`. Gives nil where it doesn't, or the reading nests too deep.
    private mutating func backReference(reading read: borrowing (inout Demangler) -> String?) -> String? {
        let start = position - 1
        guard backReferenceDepth < Self.backReferenceDepthLimit,
              let offset = base62Offset(below: start - origin) else {
            return nil
        }

        // Read at the offset, fenced at the `B`, then go on after the back-reference. Each fence lies before the last,
        // so no reading comes back to a back-reference it is inside.
        let (resume, outerEnd) = (position, end)
        (position, end) = (origin + offset, start)
        backReferenceDepth += 1
        let read = read(&self)
        backReferenceDepth -= 1
        (position, end) = (resume, outerEnd)
        return read
    }

    /// Reads a back-reference's offset: `_` for 0, or the offset less one in base 62 and then `_`.
    private mutating func base62Offset(below limit: borrowing Int) -> Int? {
        guard limit > 0 else {
            return nil
        }
        if skip("_") {
            return 0
        }

        // Read the encoded digits up to the terminator.
        let start = position
        while position < end, Self.isLetter(bytes[position]) || Self.isDigit(bytes[position]) {
            position += 1
        }
        let digits = String(decoding: bytes[start..<position], as: UTF8.self)

        // Compare in the encoded range before adding one to the offset.
        guard !digits.isEmpty, skip("_"), let number = Self.number(inBase62: digits), number < limit - 1 else {
            return nil
        }
        return number + 1
    }

    /// The number `digits` writes in base 62, as the mangler writes it, or nil where it is too large for an Int.
    private static func number(inBase62 digits: consuming String) -> Int? {
        var number = 0
        for digit in digits {
            guard let value = Mangler.base62Digits.firstIndex(of: digit) else {
                return nil
            }
            let (shifted, overflowsShift) = number.multipliedReportingOverflow(by: 62)
            let (sum, overflowsSum) = shifted.addingReportingOverflow(value)
            guard !overflowsShift, !overflowsSum else {
                return nil
            }
            number = sum
        }
        return number
    }

    /// Reads an identifier that isn't empty, as a module's, a function's or a struct's name is.
    private mutating func name() -> String? {
        guard let name = identifier(), !name.isEmpty else {
            return nil
        }
        return name
    }

    /// Reads an identifier: its length, then its text, which starts with a letter or an underscore and goes on with
    /// letters, digits and underscores. A length of 0 reads as an empty one.
    private mutating func identifier() -> String? {
        guard let length = number().flatMap({ Int(exactly: $0) }), length <= end - position else {
            return nil
        }
        let text = bytes[position..<(position + length)]
        let isIdentifier = text.enumerated().allSatisfy { index, byte in
            byte == UInt8(ascii: "_") || Self.isLetter(byte) || (index > 0 && Self.isDigit(byte))
        }
        guard isIdentifier else {
            return nil
        }
        position += length
        return String(decoding: text, as: UTF8.self)
    }

    /// Reads a number in decimal, which has no leading zero unless it is 0.
    private mutating func number() -> UInt64? {
        let start = position
        while position < end, Self.isDigit(bytes[position]) {
            position += 1
        }
        let digits = bytes[start..<position]

        // A number has digits, and only 0 itself starts with a 0.
        guard let first = digits.first, first != UInt8(ascii: "0") || digits.count == 1 else {
            return nil
        }
        return UInt64(String(decoding: digits, as: UTF8.self))
    }

    /// Moves past `text` where the symbol goes on with it, and returns whether it did.
    private mutating func skip(_ text: borrowing String) -> Bool {
        let expected = Array(text.utf8)
        guard bytes[position..<end].starts(with: expected) else {
            return false
        }
        position += expected.count
        return true
    }

    private static func isLetter(_ byte: consuming UInt8) -> Bool {
        (UInt8(ascii: "a")...UInt8(ascii: "z")).contains(byte) || (UInt8(ascii: "A")...UInt8(ascii: "Z")).contains(byte)
    }

    private static func isDigit(_ byte: borrowing UInt8) -> Bool {
        (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(byte)
    }
}
