import RayoCheckedProgram

/// Spells each Rayo function as the symbol its object code knows it by, in Rayo's own scheme: the prefix, the module,
/// the function's name, then each parameter's label, reference and type, and `E`. Every identifier is spelled as its
/// length and its text, so a symbol holds only letters, digits and underscores.
enum Mangler {
    /// The start of every symbol of the scheme. C reserves an underscore followed by a capital, so no C function's
    /// name starts with it.
    static let prefix = "_Y"

    /// The symbol of `function`, a function the source writes, such as `_Y4mainF1f0iE` for `main.f(_: Int)`.
    static func symbol(of function: FunctionDeclaration) -> String {
        var symbol = prefix + identifier(function.module.description) + "F" + identifier(function.baseName)
        for parameter in function.parameters {
            symbol += identifier(parameter.label ?? "") + reference(parameter.convention) + type(parameter.type)
        }
        return symbol + "E"
    }

    /// `text` as its length and then itself, such as `4main`, and an empty one, an unlabeled parameter's label, as `0`.
    private static func identifier(_ text: String) -> String {
        "\(text.utf8.count)\(text)"
    }

    /// The letter a parameter that borrows its argument writes before its type: `R` for `&`, `W` for `mutable &`, and
    /// none where the parameter owns its argument.
    private static func reference(_ convention: ParameterConvention) -> String {
        switch convention {
        case .owned: ""
        case .borrowed: "R"
        case .mutable: "W"
        }
    }

    /// `type` as a parameter's type is spelled: a scalar type as its letter, `A3_i` for `[3 of Int]`, `Pi` for `*Int`,
    /// and `N4main4PairE` for a struct, named by its module and its name.
    private static func type(_ type: RayoType) -> String {
        switch type {
        case .scalar(let scalar): scalar.mangledCode
        case .array(let count, let element): "A\(count)_" + self.type(element)
        case .pointer(let pointee): "P" + self.type(pointee)
        // Only a program's own module declares structs.
        case .named(let id): "N" + identifier(ModuleName.program.description) + identifier(id.name) + "E"
        case .void: preconditionFailure("no parameter is of type Void")
        }
    }
}
