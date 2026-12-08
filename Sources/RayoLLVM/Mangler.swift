import RayoCheckedProgram

/// Spells each Rayo function as the symbol its object code knows it by, in Rayo's own scheme. A module or a type that
/// the symbol has spelled already is spelled again as a back-reference to where it was first spelled.
struct Mangler {
    /// The start of every symbol of the scheme. No identifier holds a `.`, so no C function's name, nor any other
    /// language's, is ever a Rayo function's symbol.
    static let prefix = ".Y"

    /// The symbol so far, after its prefix, from whose start a back-reference counts.
    private var spelled = ""
    /// Where in the symbol each module was first spelled, but std, which has a spelling of its own.
    private var modules: [ModuleName: Int] = [:]
    /// Where in the symbol each type was first spelled, but the scalars, which each take one letter.
    private var types: [RayoType: Int] = [:]

    /// The symbol of `function`, a function the source writes, such as `.Y4mainF1f0iE` for `main.f(_: Int)`.
    static func symbol(of function: FunctionDeclaration) -> String {
        var mangler = Mangler()
        mangler.spell(function)
        return prefix + mangler.spelled
    }

    /// Spells the module, `F` and the function's name, then each parameter's label, reference and type, then `E`.
    private mutating func spell(_ function: FunctionDeclaration) {
        spell(function.module)
        spelled += "F" + Self.word(function.baseName)
        for parameter in function.parameters {
            spelled += Self.word(parameter.label ?? "") + parameter.convention.mangledCode
            spell(parameter.type)
        }
        spelled += "E"
    }

    /// Spells `module`: std as `St`, and any other as its name, or a back-reference where it was spelled already.
    private mutating func spell(_ module: ModuleName) {
        if module == .std {
            spelled += "St"
        } else if let offset = modules[module] {
            spelled += Self.backReference(to: offset)
        } else {
            modules[module] = spelled.utf8.count
            spelled += Self.word(module.description)
        }
    }

    /// Spells `type`: a scalar type as its letter, and any other as `A3_i` for `[3 of Int]`, `Pi` for `*Int` or
    /// `N4main4PairE` for a struct, named by its module and its name, or a back-reference where it was spelled already.
    private mutating func spell(_ type: RayoType) {
        if case .scalar(let scalar) = type {
            spelled += scalar.mangledCode
        } else if let offset = types[type] {
            spelled += Self.backReference(to: offset)
        } else {
            spellFirstTime(type)
        }
    }

    /// Spells `type`, which isn't a scalar, where the symbol spells it the first time, and notes where it starts.
    private mutating func spellFirstTime(_ type: RayoType) {
        let start = spelled.utf8.count
        switch type {
        case .array(let count, let element):
            spelled += "A\(count)_"
            spell(element)
        case .pointer(let pointee):
            spelled += "P"
            spell(pointee)
        // Only a program's own module declares structs.
        case .named(let id):
            spelled += "N"
            spell(ModuleName.program)
            spelled += Self.word(id.name) + "E"
        case .scalar, .void:
            preconditionFailure("a scalar is spelled as its letter, and no parameter is of type Void")
        }
        types[type] = start
    }

    /// `text` as its length and then itself, such as `4main`, and an empty one, an unlabeled parameter's label, as `0`.
    private static func word(_ text: String) -> String {
        "\(text.utf8.count)\(text)"
    }

    /// `B` and the offset, from just after the prefix, of what the symbol spelled there: `_` for 0, and any other
    /// offset less one in base 62, then `_`.
    private static func backReference(to offset: Int) -> String {
        "B" + (offset == 0 ? "" : base62(offset - 1)) + "_"
    }

    /// The digits of base 62, in order of their values.
    static let base62Digits = Array("0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ")

    /// `number` in base 62, whose digits are `0` to `9`, then `a` to `z`, then `A` to `Z`.
    private static func base62(_ number: Int) -> String {
        let digits = base62Digits
        var remaining = number
        var spelled = ""
        repeat {
            spelled = String(digits[remaining % 62]) + spelled
            remaining /= 62
        } while remaining > 0
        return spelled
    }
}
