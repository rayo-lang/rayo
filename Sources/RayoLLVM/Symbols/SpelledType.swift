import RayoCheckedModule

/// A type as a symbol names it: by the module that declares it, its name and its generic arguments. Every type is
/// spelled so, a scalar, an array and a pointer among them, as std declares them.
struct SpelledType: Hashable {
    /// A generic argument: a type, or a value, such as an array's count.
    enum Argument: Hashable {
        case type(SpelledType)
        case value(UInt64)
    }

    var module: ModuleName
    var name: String
    var arguments: [Argument]

    /// An array and a pointer are spelled as generic types, and any other type by its name alone.
    init(_ type: consuming RayoType) {
        let module = type.module
        switch type {
        case .scalar(let scalar):
            self.init(module: module, name: scalar.name, arguments: [])
        case .array(let count, let element):
            let item = SpelledType(element)
            self.init(module: module, name: Self.arrayName, arguments: [.type(item), .value(count)])
        case .pointer(let pointee):
            self.init(module: module, name: Self.pointerName, arguments: [.type(SpelledType(pointee))])
        case .named(let id):
            self.init(module: module, name: id.name, arguments: [])
        case .void:
            preconditionFailure("no parameter is of type Void")
        }
    }

    init(module: consuming ModuleName, name: consuming String, arguments: consuming [Argument]) {
        self.module = module
        self.name = name
        self.arguments = arguments
    }

    /// The name of std's array type, which `[N of T]` writes.
    static let arrayName = "Array"
    /// The name of std's pointer type, which `*T` writes.
    static let pointerName = "Pointer"
}
