import RayoCheckedModule

/// A type as a symbol names it: by the module that declares it, its name and its generic arguments. Every type is
/// spelled so, a scalar, an array and a pointer among them, as std declares them.
struct SpelledType: Hashable {
    /// A generic argument: a type, or a value, such as an array's count.
    enum Argument: Hashable {
        case type(SpelledType)
        case value(Int)
    }

    var module: ModuleName
    var name: String
    var arguments: [Argument]

    /// Built-in types belong to std. User-defined types belong to the module declaring the function.
    init(_ type: consuming RayoType, in module: consuming ModuleName) {
        switch type {
        case .scalar(let scalar):
            self.init(module: .std, name: scalar.name, arguments: [])
        case .array(let count, let element):
            let item = SpelledType(element, in: module)
            self.init(module: .std, name: Self.arrayName, arguments: [.type(item), .value(count)])
        case .pointer(let pointee):
            self.init(module: .std, name: Self.pointerName, arguments: [.type(SpelledType(pointee, in: module))])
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
