import RayoCheckedModule
import RayoDiagnostics
import RayoSource
import RayoSyntax

/// The names a function body sees beyond its own locals: the module's own types and functions, and the prelude's
/// functions and types that none of them shadows.
struct Declarations {
    /// The module's top-level names, known before any of its declarations is declared.
    private let names: TopLevelNames
    /// The machine the module is compiled for, which decides the types C's integer aliases name.
    private let target: Target
    private var functions: [String: [Signature]] = [:]
    /// Each struct's static functions, by the name a call writes after the struct's.
    private var staticFunctions: [StructID: [String: [Signature]]] = [:]
    /// Each struct's methods, by the name a call writes after a value of the struct.
    private var methods: [StructID: [String: [Signature]]] = [:]
    /// The module's types of every kind.
    var types = NamedTypes()
    /// The primary initializer of each struct that can be laid out.
    private var primaryInitializers: [StructID: Signature] = [:]
    /// The names of the functions whose declarations failed, whose uses report nothing more.
    private var failedFunctions: Set<String> = []
    /// The names of the functions and enum cases whose declarations failed in each struct's body, whose uses report
    /// nothing more.
    private var failedMembers: [StructID: Set<String>] = [:]

    /// Declarations of a module whose top-level names are `names`, compiled for `target`, holding none of the module's
    /// declarations yet.
    init(names: TopLevelNames, for target: Target) {
        self.names = names
        self.target = target
    }

    /// Declares `signature`, unless a function with its name, labels and parameter types is declared already, and
    /// returns whether it did.
    mutating func declare(_ signature: Signature) -> Bool {
        guard let declared = Self.adding(signature, to: functions[signature.name, default: []]) else {
            return false
        }
        functions[signature.name] = declared
        return true
    }

    /// Declares `signature` as the static function `name` of the struct `id`, unless one with its name, labels and
    /// parameter types is declared already, and returns whether it did.
    mutating func declareStatic(_ signature: Signature, named name: String, of id: StructID) -> Bool {
        // Add it to the functions of its name, unless a call couldn't tell it apart from one of them.
        let others = staticFunctions[id, default: [:]][name, default: []]
        guard let declared = Self.adding(signature, to: others) else {
            return false
        }
        staticFunctions[id, default: [:]][name] = declared
        return true
    }

    /// `others`, functions of one name, with `signature` added, or nil where one of them takes arguments with the
    /// labels and parameter types it takes, so no call could tell the two apart.
    private static func adding(_ signature: Signature, to others: [Signature]) -> [Signature]? {
        others.contains { $0.takesArguments(like: signature) } ? nil : others + [signature]
    }

    /// Declares `signature` as the method `name` of the struct `id`, and returns nil, unless a method declared
    /// already takes arguments with its labels and parameter types, which it returns, and which it isn't declared
    /// beside, whether or not the two take `self` alike.
    mutating func declareMethod(_ signature: Signature, named name: String, of id: StructID) -> Signature? {
        // Find a method that no call could tell apart from this one.
        let others = methods[id, default: [:]][name, default: []]
        if let clash = others.first(where: { $0.takesArguments(like: signature) }) {
            return clash
        }

        // Add this one after the others of its name.
        methods[id, default: [:]][name] = others + [signature]
        return nil
    }

    /// The methods of the struct `id` called `name`.
    func methods(named name: String, of id: StructID) -> [Signature] {
        methods[id]?[name] ?? []
    }

    /// The static functions of the struct `id` called `name`.
    func staticFunctions(named name: String, of id: StructID) -> [Signature] {
        staticFunctions[id]?[name] ?? []
    }

    /// Declares `name` as the name of a function whose declaration failed, whose uses report nothing more.
    mutating func declareFailedFunction(named name: String) {
        failedFunctions.insert(name)
    }

    /// Whether the declaration of a function called `name` failed.
    func hasFailedFunction(named name: String) -> Bool {
        failedFunctions.contains(name)
    }

    /// Declares `name` as the name of a function or an enum case whose declaration failed in the body of the struct
    /// `id`, whose uses report nothing more.
    mutating func declareFailedMember(named name: String, of id: StructID) {
        failedMembers[id, default: []].insert(name)
    }

    /// Whether the declaration of a function or an enum case called `name` failed in the body of the struct `id`.
    func hasFailedMember(named name: String, of id: StructID) -> Bool {
        failedMembers[id]?.contains(name) ?? false
    }

    /// Declares the function whose signature is `initializer` as the primary initializer of the struct `id`.
    mutating func declarePrimaryInitializer(_ initializer: Signature, of id: StructID) {
        primaryInitializers[id] = initializer
    }

    /// Declares the prelude's functions of `signatures`, except those the module's own declarations shadow.
    mutating func declarePrelude(_ signatures: [Signature]) {
        // A type of the module shadows every prelude function of its name. A function of the module shadows only the
        // one it takes arguments like, which `declare` leaves out, and overloads the rest.
        for signature in signatures where kind(of: signature.name) != .type {
            _ = declare(signature)
        }
    }

    /// The kind of the module's declarations that `name` belongs to, nil when no type or function of the module has it.
    func kind(of name: String) -> TopLevelNames.Kind? {
        names.kind(of: name)
    }

    func functions(named name: String) -> [Signature] {
        functions[name, default: []]
    }

    /// The primary initializer of the struct `id`, which must be laid out.
    func primaryInitializer(of id: StructID) -> Signature {
        // The checker declares the primary initializer of every struct that can be laid out before it checks a body,
        // and a body reaches no struct that can't.
        guard let initializer = primaryInitializers[id] else {
            preconditionFailure("'\(id.name)' has no primary initializer declared")
        }
        return initializer
    }

    /// The prelude type called `name`, one of C's integer aliases among them, or nil where no prelude type has the
    /// name or a type or a function of the module shadows it.
    func preludeType(named name: String) -> RayoType? {
        guard kind(of: name) == nil else {
            return nil
        }
        return RayoType.prelude(named: name) ?? CIntegerAlias(rawValue: name).map { .scalar($0.type(on: target)) }
    }

    /// The name an error gives `type`, which tells a prelude type apart from the module's declaration of its name.
    func typeName(of type: RayoType) -> TypeName {
        // A C alias is the program's own spelling, and resolves only where nothing of the module shadows it.
        if case .scalar(let scalar) = type, let alias = scalar.alias {
            return .named(alias.rawValue)
        }
        let name = type.description

        return switch type {
        // A named type is the module's own, so its name alone tells it apart.
        case .named:
            .named(name)
        // A prelude type is shadowed where a type or a function of the module has its name.
        case .scalar, .void:
            kind(of: name) == nil ? .named(name) : .shadowedPrelude(name)
        // An array is named by its count and its element's name.
        case .array(let count, let element):
            .named("[\(count) of \(typeName(of: element))]")
        // A pointer is named by its pointee's name.
        case .pointer(let pointee):
            .named("*\(typeName(of: pointee))")
        }
    }

    /// Whether `name` reaches the prelude's `ptr(to:)`: it is its name, and no type or function of the module shadows
    /// it.
    func reachesAddressBuiltin(named name: String) -> Bool {
        name == Builtin.addressName && kind(of: name) == nil
    }

    /// The type that `type` names, written in the body of the struct `owner` where there is one, which `Self` names,
    /// or nil after reporting a name that names no type, or an array or a pointer that can't be.
    func resolve(_ type: TypeExpr, insideBodyOf owner: StructID?, reporting errors: ErrorList) -> RayoType? {
        switch type {
        // `()` is Void.
        case .void:
            .void
        // `Self` names the struct whose body it is written in.
        case .named(Keyword.Self.rawValue, let range):
            resolveSelf(insideBodyOf: owner, at: range, reporting: errors)
        // A name names one of the module's types, or one of the prelude's types that no function shadows.
        case .named(let name, let range):
            resolve(named: name, at: range, reporting: errors)
        // An array holds values of its element's type.
        case .array(let count, let element, let range):
            resolveArray(of: count, element, at: range, insideBodyOf: owner, reporting: errors)
        // A pointer holds the address of a value of its pointee's type.
        case .pointer(let pointee, _):
            resolvePointer(to: pointee, insideBodyOf: owner, reporting: errors)
        }
    }

    /// The struct `owner`, which `Self`, written at `range`, names in its body, or nil after reporting `Self` outside
    /// every type's body. A struct that can't be laid out names no type, as its name would.
    private func resolveSelf(
        insideBodyOf owner: StructID?,
        at range: SourceLocation,
        reporting errors: ErrorList,
    ) -> RayoType? {
        guard let owner else {
            errors.report(.selfOutsideType, at: range)
            return nil
        }
        return resolve(named: owner.name, at: range, reporting: errors)
    }

    /// Whether a value of `type`, which the source gives at `range`, may lie on the stack, reporting it where it is
    /// too large to.
    func fitsOnStack(_ type: RayoType, at range: SourceLocation, reporting errors: ErrorList) -> Bool {
        if types.fitsOnStack(type) {
            return true
        }
        errors.report(.tooLargeForStack(type: typeName(of: type)), at: range)
        return false
    }

    /// `value`, where a value of its type may lie on the stack, or nil after reporting it, at its own range, where it
    /// is too large to.
    func fittingOnStack(_ value: CheckedExpr, reporting errors: ErrorList) -> CheckedExpr? {
        fitsOnStack(value.type, at: value.range, reporting: errors) ? value : nil
    }

    /// The array of `count` values of the type `element` names, which the source writes at `range`, or nil after
    /// reporting an element type that names no type or names Void, or an array whose size in bytes doesn't fit in
    /// an Int.
    private func resolveArray(
        of count: UInt64,
        _ element: TypeExpr,
        at range: SourceLocation,
        insideBodyOf owner: StructID?,
        reporting errors: ErrorList,
    ) -> RayoType? {
        // An element type that names no type was reported.
        guard let elementType = resolve(element, insideBodyOf: owner, reporting: errors) else {
            return nil
        }
        // No element holds a Void value.
        guard elementType != .void else {
            errors.report(.voidElement(type: typeName(of: .void)), at: element.location)
            return nil
        }

        // An array's size in bytes must fit in an Int, which counts its elements too, even ones that take no memory.
        // A field's array is resolved before the types are laid out, so its size is checked with its type's.
        let array = Int(exactly: count).map { RayoType.array(count: $0, element: elementType) }
        guard let array, types.fitsInMemory(array) else {
            errors.report(.arrayTooLarge, at: range)
            return nil
        }
        return array
    }

    /// The pointer to a value of the type `pointee` names, or nil after reporting a pointee type that names no type or
    /// names Void.
    private func resolvePointer(
        to pointee: TypeExpr,
        insideBodyOf owner: StructID?,
        reporting errors: ErrorList,
    ) -> RayoType? {
        // A pointee type that names no type was reported.
        guard let pointeeType = resolve(pointee, insideBodyOf: owner, reporting: errors) else {
            return nil
        }
        // No value of Void lies at an address.
        guard pointeeType != .void else {
            errors.report(.voidPointee(type: typeName(of: .void)), at: pointee.location)
            return nil
        }
        return .pointer(pointeeType)
    }

    /// Resolves `name` to one of the module's types or one of the prelude's types that no function shadows, or
    /// reports that `name`, written at `range`, names neither, and returns nil.
    private func resolve(named name: String, at range: SourceLocation, reporting errors: ErrorList) -> RayoType? {
        // A type of the module shadows the prelude's type of its name. One that failed names no type, and taints the
        // body that names it, which reports nothing more. A type that can't be laid out has a type, which no stage
        // after checking can use, so it names none either.
        if types.isDeclared(name) {
            guard let type = types.type(named: name), !types.hasFailed(named: name) else {
                errors.taints.taint()
                return nil
            }
            return type
        }
        // A function shadows it too, though it names no type. The module's names are known before any is declared, so
        // a type written before the function is declared, such as a field's, is shadowed as well. Such a name, and
        // one that no prelude type has, names no type, and is reported where it is written.
        guard let resolved = preludeType(named: name) else {
            errors.report(.notAType(name: name), at: range)
            return nil
        }
        return resolved
    }
}
