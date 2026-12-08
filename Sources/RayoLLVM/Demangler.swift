import RayoCheckedProgram

/// Reads a symbol of Rayo's scheme back into the qualified name of the function it names, as the program's text
/// writes it, such as `main.f(_: Int)` for `_Y4mainF1f0iE`.
struct Demangler {
    /// The most back-references a reading follows one inside another, a guard beside the fence each one sets.
    private static let backReferenceDepthLimit = 64

    private let bytes: [UInt8]
    private var position = 0
    /// Where the reading must stop: the symbol's end, or, inside a back-reference, the `B` that points there, since
    /// what it points at ends before it.
    private var end: Int
    /// How many back-references the reading is inside.
    private var backReferenceDepth = 0

    private init(_ symbol: String) {
        bytes = Array(symbol.utf8)
        end = bytes.count
    }

    /// Where a back-reference's offsets count from: just after the prefix.
    private var origin: Int { FunctionDeclaration.mangledSymbolPrefix.utf8.count }

    /// The qualified name of the function `symbol` names, or nil where `symbol` doesn't read as the scheme's grammar.
    static func qualifiedName(of symbol: String) -> String? {
        var demangler = Demangler(symbol)
        return demangler.function()
    }

    /// Reads the whole symbol: the prefix, the module, `F` and the function's name, then its parameters up to `E`.
    private mutating func function() -> String? {
        guard skip(FunctionDeclaration.mangledSymbolPrefix), let module = module(), skip("F"), let base = name() else {
            return nil
        }

        var parameters: [(label: String?, type: String)] = []
        while !skip("E") {
            guard let parameter = parameter() else { return nil }
            parameters.append(parameter)
        }

        // A symbol ends with its function's `E`.
        guard position == end else { return nil }
        return "\(module).\(FunctionDeclaration.name(base, parameters: parameters))"
    }

    /// Reads a parameter: its label, how it takes its argument, and its type, spelled as `&Int` is.
    private mutating func parameter() -> (label: String?, type: String)? {
        guard let label = identifier() else { return nil }
        let convention = convention()
        guard let type = type() else { return nil }
        return (label.isEmpty ? nil : label, convention.reference + type)
    }

    /// Reads how a parameter takes its argument, from the letter before its type, or none where it owns it.
    private mutating func convention() -> ParameterConvention {
        for convention in ParameterConvention.allCases where !convention.mangledCode.isEmpty {
            if skip(convention.mangledCode) { return convention }
        }
        return .owned
    }

    /// Reads a module: `St` for std, its name, or a back-reference to one.
    private mutating func module() -> String? {
        if skip("St") { return "std" }
        if skip("B") { return backReference { $0.module() } }
        return name()
    }

    /// Reads a type, and spells it as the program's text does: a scalar's letter, an array's `A`, a pointer's `P`, a
    /// struct's `N` with its module and its name, or a back-reference to one of those.
    private mutating func type() -> String? {
        if skip("B") { return backReference { $0.type() } }
        if skip("A") {
            guard let count = number(), skip("_"), let element = type() else { return nil }
            return "[\(count) of \(element)]"
        }
        if skip("P") { return type().map { "*\($0)" } }
        // A struct is spelled by its name alone, as its module's own code names it, so its module is read and left out.
        if skip("N") {
            guard module() != nil, let structName = name(), skip("E") else { return nil }
            return structName
        }

        // Any other type is a scalar's letter.
        guard position < end else { return nil }
        guard let scalar = ScalarType(mangledCode: String(decoding: [bytes[position]], as: UTF8.self)) else {
            return nil
        }
        position += 1
        return scalar.name
    }

    /// Reads the rest of a back-reference after its `B`, its offset, and then what `read` reads where the offset
    /// points, which must end before the `B`. Gives nil where it doesn't, or the reading nests too deep.
    private mutating func backReference(reading read: (inout Demangler) -> String?) -> String? {
        let start = position - 1
        guard let offset = base62Offset(), origin + offset < start,
              backReferenceDepth < Self.backReferenceDepthLimit else { return nil }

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
    private mutating func base62Offset() -> Int? {
        if skip("_") { return 0 }
        let start = position
        while position < end, Self.isLetter(bytes[position]) || Self.isDigit(bytes[position]) {
            position += 1
        }
        let digits = String(decoding: bytes[start..<position], as: UTF8.self)
        guard !digits.isEmpty, skip("_"), let number = Self.number(inBase62: digits) else { return nil }
        return number + 1
    }

    /// The number `digits` writes in base 62, as the mangler writes it, or nil where it is too large for an Int.
    private static func number(inBase62 digits: String) -> Int? {
        var number = 0
        for digit in digits {
            guard let value = Mangler.base62Digits.firstIndex(of: digit) else { return nil }
            let (shifted, overflowsShift) = number.multipliedReportingOverflow(by: 62)
            let (sum, overflowsSum) = shifted.addingReportingOverflow(value)
            guard !overflowsShift, !overflowsSum else { return nil }
            number = sum
        }
        return number
    }

    /// Reads an identifier that isn't empty, as a module's, a function's or a struct's name is.
    private mutating func name() -> String? {
        guard let name = identifier(), !name.isEmpty else { return nil }
        return name
    }

    /// Reads an identifier: its length, then its text, which starts with a letter or an underscore and goes on with
    /// letters, digits and underscores. A length of 0 reads as an empty one.
    private mutating func identifier() -> String? {
        guard let length = number(), length <= end - position else { return nil }
        let text = bytes[position..<(position + length)]
        let isIdentifier = text.enumerated().allSatisfy { index, byte in
            byte == UInt8(ascii: "_") || Self.isLetter(byte) || (index > 0 && Self.isDigit(byte))
        }
        guard isIdentifier else { return nil }
        position += length
        return String(decoding: text, as: UTF8.self)
    }

    /// Reads a number in decimal, which has no leading zero unless it is 0.
    private mutating func number() -> Int? {
        let start = position
        while position < end, Self.isDigit(bytes[position]) { position += 1 }
        let digits = bytes[start..<position]

        // A number has digits, and only 0 itself starts with a 0.
        guard let first = digits.first, first != UInt8(ascii: "0") || digits.count == 1 else { return nil }
        return Int(String(decoding: digits, as: UTF8.self))
    }

    /// Moves past `text` where the symbol goes on with it, and returns whether it did.
    private mutating func skip(_ text: String) -> Bool {
        let expected = Array(text.utf8)
        guard bytes[position..<end].starts(with: expected) else { return false }
        position += expected.count
        return true
    }

    private static func isLetter(_ byte: UInt8) -> Bool {
        (UInt8(ascii: "a")...UInt8(ascii: "z")).contains(byte) || (UInt8(ascii: "A")...UInt8(ascii: "Z")).contains(byte)
    }

    private static func isDigit(_ byte: UInt8) -> Bool {
        (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(byte)
    }
}
