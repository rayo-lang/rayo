import RayoCheckedProgram

/// Reads a symbol of Rayo's scheme back into the qualified name of the function it names, as the program's text
/// writes it, such as `main.f(_: Int)` for `_Y4mainF1f0iE`.
struct Demangler {
    private let bytes: [UInt8]
    private var position = 0

    private init(_ symbol: String) {
        bytes = Array(symbol.utf8)
    }

    /// The qualified name of the function `symbol` names, or nil where `symbol` isn't one the scheme gives.
    static func qualifiedName(of symbol: String) -> String? {
        var demangler = Demangler(symbol)
        return demangler.function()
    }

    /// Reads the whole symbol: the prefix, the module, `F` and the function's name, then its parameters up to `E`.
    private mutating func function() -> String? {
        guard consume(Mangler.prefix), let module = name(), consume("F"), let base = name() else { return nil }

        var parameters: [(label: String?, type: String)] = []
        while !consume("E") {
            guard let parameter = parameter() else { return nil }
            parameters.append(parameter)
        }

        // A symbol ends with its function's `E`.
        guard position == bytes.count else { return nil }
        return "\(module).\(FunctionDeclaration.name(base, parameters: parameters))"
    }

    /// Reads a parameter: its label, empty where it has none, then `R` or `W` where it borrows its argument, then its
    /// type, which comes spelled after its reference, such as `&Int`.
    private mutating func parameter() -> (label: String?, type: String)? {
        guard let label = identifier() else { return nil }
        let convention = convention()
        guard let type = type() else { return nil }
        return (label.isEmpty ? nil : label, convention.reference + type)
    }

    /// Reads how a parameter takes its argument: `R` where it borrows it, `W` where it borrows it for change, and
    /// nothing where it owns it.
    private mutating func convention() -> ParameterConvention {
        if consume("R") { return .borrowed }
        if consume("W") { return .mutable }
        return .owned
    }

    /// Reads a type, and spells it as the program's text does: a scalar's letter, an array's `A`, a pointer's `P`, or
    /// a struct's `N` with its module and its name.
    private mutating func type() -> String? {
        if consume("A") {
            guard let count = number(), consume("_"), let element = type() else { return nil }
            return "[\(count) of \(element)]"
        }
        if consume("P") { return type().map { "*\($0)" } }
        // A struct is spelled by its name alone, as its module's own code names it, so its module is read and left out.
        if consume("N") {
            guard name() != nil, let structName = name(), consume("E") else { return nil }
            return structName
        }

        // Any other type is a scalar's letter.
        guard position < bytes.count else { return nil }
        guard let scalar = ScalarType(mangledCode: String(decoding: [bytes[position]], as: UTF8.self)) else {
            return nil
        }
        position += 1
        return scalar.name
    }

    /// Reads an identifier that isn't empty, as a module's, a function's or a struct's name is.
    private mutating func name() -> String? {
        guard let name = identifier(), !name.isEmpty else { return nil }
        return name
    }

    /// Reads an identifier: its length, then its text, which starts with a letter or an underscore and goes on with
    /// letters, digits and underscores. A length of 0 reads as an empty one.
    private mutating func identifier() -> String? {
        guard let length = number(), length <= bytes.count - position else { return nil }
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
        while position < bytes.count, Self.isDigit(bytes[position]) { position += 1 }
        let digits = bytes[start..<position]

        // A number has digits, and only 0 itself starts with a 0.
        guard let first = digits.first, first != UInt8(ascii: "0") || digits.count == 1 else { return nil }
        return Int(String(decoding: digits, as: UTF8.self))
    }

    /// Moves past `text` where the symbol goes on with it, and returns whether it did.
    private mutating func consume(_ text: String) -> Bool {
        let expected = Array(text.utf8)
        guard bytes[position...].starts(with: expected) else { return false }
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
