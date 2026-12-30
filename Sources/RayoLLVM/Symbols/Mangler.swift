import RayoCheckedModule
import RayoSource

/// Spells each Rayo function as the symbol its object code knows it by, in Rayo's own scheme. Every type is spelled
/// alike, by its module, its name and its generic arguments, and a module or a type that the symbol has spelled already
/// is spelled again as a back-reference to where it was first spelled.
struct Mangler {
    /// The start of every symbol of the scheme. No identifier holds a `.`, so no C function's name, nor any other
    /// language's, is ever a Rayo function's symbol.
    static let prefix = ".Y"
    /// The letter after a type that comes before the module that adds the function to it, where that isn't the type's.
    static let extendingModuleCode = "E"
    /// The letter after a type that makes the symbol of one of its initializers, before its parameters.
    static let initializerCode = "I"
    /// The letter after a type that makes the symbol of its `deinit`.
    static let deinitializerCode = "D"
    /// The letter after a type that makes the symbol of the function that destroys a value of it.
    static let destroyCode = "X"
    /// The name that an initializer reads back as, after its type.
    static let initializerName = "init"
    /// The name that a `deinit` reads back as, after its type.
    static let deinitializerName = "deinit"
    /// The name that the function that destroys a value reads back as, after its type.
    static let destroyName = "destroy"

    /// The symbol so far, after its prefix, from whose start a back-reference counts.
    private var spelled = ""
    /// Where in the symbol each module was first spelled.
    private var modules: [ModuleName: Int] = [:]
    /// Where in the symbol each type was first spelled.
    private var types: [SpelledType: Int] = [:]

    /// The symbol of `function`, a function the source writes, such as `.Y4mainF1f0N3std3IntEE` for `main.f(_: Int)`.
    static func symbol(of function: borrowing FunctionDeclaration) -> String {
        var mangler = Mangler()
        mangler.spell(function)
        return prefix + mangler.spelled
    }

    /// The symbol of the function that destroys a value of `type`, such as `.YN4main5TorchEX` for `main.Torch`.
    static func symbol(destroying type: borrowing RayoType) -> String {
        var mangler = Mangler()
        mangler.spell(SpelledType(copy type))
        return prefix + mangler.spelled + destroyCode
    }

    /// Spells the function's owner and its name, then each parameter's label, reference and type, then `E`. A static
    /// function starts with its struct, spelled as a type, and `S`, and a method with its struct and `M`; any other
    /// with its module and `F`. An initializer has no name, so its type and `I` come before its parameters. A type has
    /// one `deinit` at most, so its type and `D` are all it takes. A function that another module adds to a type has
    /// `E` and that module right after the type.
    private mutating func spell(_ function: borrowing FunctionDeclaration) {
        switch function.owner {
        case .deinitializer(let owner):
            spell(SpelledType(.named(.structure(owner))))
            spelled += Self.deinitializerCode
            return
        case .initializer(let owner):
            spell(owner, extendedBy: function)
            spelled += Self.initializerCode
        case .module:
            spell(function.module)
            spelled += "F" + Self.word(function.ownName)
        case .staticFunction(let owner),
            .method(let owner):
            spell(owner, extendedBy: function)
            let tag = if case .method = function.owner {
                "M"
            } else {
                "S"
            }
            spelled += tag + Self.word(function.ownName)
        }
        for parameter in function.parameters {
            spelled += Self.word(parameter.label ?? "") + parameter.convention.mangledCode
            spell(SpelledType(parameter.type))
        }
        spelled += "E"
    }

    /// Spells `owner`, the type that `function` is a member of, and the module that adds the function to it where that
    /// isn't the type's own.
    private mutating func spell(_ owner: borrowing RayoType, extendedBy function: borrowing FunctionDeclaration) {
        spell(SpelledType(copy owner))
        if function.extendedModule != nil {
            spelled += Self.extendingModuleCode
            spell(function.module)
        }
    }

    /// Spells `module` as its name, or as a back-reference where the symbol spelled it already.
    private mutating func spell(_ module: consuming ModuleName) {
        if let offset = modules[copy module] {
            spelled += Self.backReference(to: offset)
        } else {
            modules[copy module] = spelled.utf8.count
            spelled += Self.word(module.description)
        }
    }

    /// Spells `type` as `N`, its module, its name, its generic arguments between `I` and `E`, and `E`, or as a
    /// back-reference where the symbol spelled it already.
    private mutating func spell(_ type: consuming SpelledType) {
        if let offset = types[copy type] {
            spelled += Self.backReference(to: offset)
            return
        }

        let start = spelled.utf8.count
        spelled += "N"
        spell(type.module)
        spelled += Self.word(type.name)
        if !type.arguments.isEmpty {
            spelled += "I"
            for argument in type.arguments {
                spell(argument)
            }
            spelled += "E"
        }
        spelled += "E"
        types[type] = start
    }

    /// Spells a generic argument: a type, or a value as `K`, the number and `_`.
    private mutating func spell(_ argument: borrowing SpelledType.Argument) {
        switch argument {
        case .type(let type):
            spell(type)
        case .value(let value):
            spelled += "K\(value)_"
        }
    }

    /// The word of `name` as its length and then itself, such as `4main`, and an empty one, an unlabeled parameter's
    /// label, as `0`. A name that is a keyword leaves out its backticks, since tools quote a symbol that holds one.
    private static func word(_ name: borrowing String) -> String {
        let word = name.withoutBackticks
        return "\(word.utf8.count)\(word)"
    }

    /// `B` and the offset, from just after the prefix, of what the symbol spelled there: `_` for 0, and any other
    /// offset less one in base 62, then `_`.
    private static func backReference(to offset: borrowing Int) -> String {
        "B" + (offset == 0 ? "" : base62(offset - 1)) + "_"
    }

    /// The digits of base 62, in order of their values.
    static let base62Digits = Array("0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ")

    /// `number` in base 62, whose digits are `0` to `9`, then `a` to `z`, then `A` to `Z`.
    private static func base62(_ number: consuming Int) -> String {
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
