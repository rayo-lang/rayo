import RayoCheckedProgram

/// A type as a symbol names it: by the module that declares it, its name and its generic arguments. Every type is
/// spelled so, a scalar, an array and a pointer among them, as std declares them.
struct SpelledType {
    /// A generic argument: a type, or a value, such as an array's count.
    enum Argument {
        case type(SpelledType)
        case value(Int)
    }

    var module: ModuleName
    var name: String
    var arguments: [Argument]

    /// `type` as a symbol names it: a scalar as std's type of its name, `[3 of Int]` as std's `Array<Int, 3>`, `*Int`
    /// as std's `Pointer<Int>`, and a struct as the program's type of its name.
    init(_ type: RayoType) {
        switch type {
        case .scalar(let scalar):
            self.init(module: .std, name: scalar.name, arguments: [])
        case .array(let count, let element):
            self.init(module: .std, name: Self.arrayName, arguments: [.type(SpelledType(element)), .value(count)])
        case .pointer(let pointee):
            self.init(module: .std, name: Self.pointerName, arguments: [.type(SpelledType(pointee))])
        // Only a program's own module declares structs.
        case .named(let id):
            self.init(module: .program, name: id.name, arguments: [])
        case .void:
            preconditionFailure("no parameter is of type Void")
        }
    }

    init(module: ModuleName, name: String, arguments: [Argument]) {
        self.module = module
        self.name = name
        self.arguments = arguments
    }

    /// The name of std's array type, which `[N of T]` writes.
    static let arrayName = "Array"
    /// The name of std's pointer type, which `*T` writes.
    static let pointerName = "Pointer"

    /// The type as a symbol spells it with no back-reference in it, which tells it apart from every other type.
    var fullSpelling: String {
        let arguments = arguments.map { argument in
            switch argument {
            case .type(let type): type.fullSpelling
            case .value(let value): "K\(value)_"
            }
        }
        let generics = arguments.isEmpty ? "" : "I" + arguments.joined() + "E"
        return "N\(module.description.utf8.count)\(module)\(name.utf8.count)\(name)" + generics + "E"
    }
}
