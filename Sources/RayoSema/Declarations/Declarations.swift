import RayoCheckedModule
import RayoDiagnostics
import RayoSource
import RayoSyntax

/// The names a function body sees beyond its own locals: the module's own types and functions, and the prelude's
/// functions and types that none of them shadows.
struct Declarations {
    /// Finds the types that signatures and bodies write, among the module's laid out types and the prelude's.
    private let resolver: TypeResolver<NamedTypes>
    /// The module's own functions, by name.
    private var functions: [String: [Signature]] = [:]
    /// The prelude's functions, by name, but for those of a name that a type of the module has.
    private let preludeFunctions: [String: [Signature]]
    /// What the body of each struct and enum declares, the prelude's among them.
    private(set) var members: [StructID: DeclaredMembers]
    /// The primary initializer of each struct that can be laid out, the prelude's among them.
    private(set) var primaryInitializers: [StructID: Signature]
    /// The names of the functions whose declarations failed, whose uses report nothing more, the prelude's among them.
    private(set) var failedFunctions: Set<String>
    /// The functions that fail though each of their types is known, as a second C function of one symbol does.
    private var rejectedFunctions: Set<FunctionID> = []

    /// The module's types of every kind.
    var types: NamedTypes {
        resolver.types
    }

    /// The declarations of a module that sees `prelude` and whose types `resolver` finds, holding none of its own
    /// functions yet.
    init(resolver: consuming TypeResolver<NamedTypes>, seeing prelude: borrowing ExportedDeclarations) {
        // A value of a prelude type has its members even where the module shadows the type's name.
        members = prelude.members
        primaryInitializers = prelude.primaryInitializers

        // A type of the module shadows every prelude function of its name.
        let isVisible = { [resolver] (name: String) in resolver.kind(of: name) != .type }
        preludeFunctions = Dictionary(grouping: prelude.functions.filter { isVisible($0.name) }, by: \.name)
        failedFunctions = prelude.failedFunctions.filter(isVisible)
        self.resolver = resolver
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

    /// Declares `enumCase` as a case of the enum `id`.
    mutating func declare(_ enumCase: consuming CaseMember, of id: consuming StructID) {
        members[id, default: DeclaredMembers()].declare(enumCase)
    }

    /// Declares `signature` as the static function `name` of the struct or enum `id`, unless a call couldn't tell it
    /// apart from a case or another static function of the name, and returns whether it did.
    mutating func declareStatic(
        _ signature: consuming Signature,
        named name: borrowing String,
        of id: consuming StructID,
    ) -> Bool {
        members[id, default: DeclaredMembers()].declareStatic(signature, named: name)
    }

    /// `others`, functions of one name, with `signature` added, or nil where one of them takes arguments with the
    /// labels and parameter types it takes, so no call could tell the two apart.
    private static func adding(_ signature: Signature, to others: [Signature]) -> [Signature]? {
        others.contains { $0.takesArguments(like: signature) } ? nil : others + [signature]
    }

    /// Declares `signature` as the method `name` of the struct or enum `id`, and returns nil, unless a method declared
    /// already takes arguments with its labels and parameter types, which it returns, and which it isn't declared
    /// beside, whether or not the two take `self` alike.
    mutating func declareMethod(
        _ signature: consuming Signature,
        named name: borrowing String,
        of id: consuming StructID,
    ) -> Signature? {
        members[id, default: DeclaredMembers()].declareMethod(signature, named: name)
    }

    /// Declares `name` as the name of a function whose declaration failed, whose uses report nothing more, unless it is
    /// `_`, which names nothing.
    mutating func declareFailedFunction(named name: String) {
        if name != "_" {
            failedFunctions.insert(name)
        }
    }

    /// Declares the function of `signature` as one that fails, which was reported. The checked program holds no
    /// declaration of it, and the uses of its name report nothing more.
    mutating func reject(_ signature: borrowing Signature) {
        guard case .callee(.function(let id)) = signature.target else {
            preconditionFailure("a built-in's declaration can't fail")
        }
        rejectedFunctions.insert(id)
        declareFailedFunction(named: signature.name)
    }

    /// Whether the function `id`, which `signature` declares, failed: a type of its signature did, or it was rejected.
    func hasFailed(_ id: borrowing FunctionID, declaredAs signature: borrowing Signature) -> Bool {
        rejectedFunctions.contains(copy id) || signature.hasFailed
    }

    /// Whether the declaration of a function called `name` failed.
    func hasFailedFunction(named name: String) -> Bool {
        failedFunctions.contains(name)
    }

    /// Declares `name` as the name of a member whose declaration failed in the body of the struct or enum `id`, whose
    /// uses report nothing more, unless it is `_`, which names nothing.
    mutating func declareFailedMember(named name: consuming String, of id: consuming StructID) {
        if name != "_" {
            members[id, default: DeclaredMembers()].declareFailed(named: name)
        }
    }

    /// Declares the function whose signature is `initializer` as the primary initializer of the struct `id`.
    mutating func declarePrimaryInitializer(_ initializer: Signature, of id: StructID) {
        primaryInitializers[id] = initializer
    }

    /// The kind of the module's declarations that `name` belongs to, nil when no type or function of the module has it.
    func kind(of name: borrowing String) -> TopLevelNames.Kind? {
        resolver.kind(of: copy name)
    }

    /// The functions called `name` that a call may reach, the module's own first. One of them shadows the prelude's
    /// that it takes arguments like, and overloads the rest.
    func functions(named name: String) -> [Signature] {
        // Most names belong to one module's functions alone.
        let shared = preludeFunctions[name, default: []]
        guard let own = functions[name] else {
            return shared
        }

        // Leave out what the module's own shadow.
        return own + shared.filter { other in !own.contains { $0.takesArguments(like: other) } }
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

    /// The prelude type called `name`, or nil where no prelude type has the name or the module shadows it.
    func preludeType(named name: borrowing String) -> RayoType? {
        resolver.preludeType(named: name)
    }

    /// The name an error gives `type`, which tells a prelude type apart from the module's declaration of its name.
    func typeName(of type: borrowing RayoType) -> TypeName {
        resolver.typeName(of: type)
    }

    /// Whether `name` reaches the prelude's `ptr(to:)`: it is its name, and no type or function of the module shadows
    /// it.
    func reachesAddressBuiltin(named name: String) -> Bool {
        name == Builtin.addressName && kind(of: name) == nil
    }

    /// The type that `type` names, written in the body of the struct `owner` where there is one, which `Self` names,
    /// or nil where its declaration failed, or after reporting a name that names no type, or an array or a pointer that
    /// can't be.
    func resolve(
        _ type: borrowing TypeExpr,
        insideBodyOf owner: borrowing StructID?,
        reporting errors: borrowing some ErrorReporter,
    ) -> RayoType? {
        resolver.resolve(type, insideBodyOf: owner, reporting: errors)
    }

    /// Whether a value of `type`, which the source gives at `range`, may lie on the stack, reporting it where it is
    /// too large to.
    func fitsOnStack(_ type: RayoType, at range: SourceLocation, reporting errors: some ErrorReporter) -> Bool {
        if types.fitsOnStack(type) {
            return true
        }
        errors.report(.tooLargeForStack(type: typeName(of: type)), at: range)
        return false
    }

    /// `value`, where a value of its type may lie on the stack, or nil after reporting it, at its own range, where it
    /// is too large to.
    func fittingOnStack(_ value: CheckedExpr, reporting errors: some ErrorReporter) -> CheckedExpr? {
        fitsOnStack(value.type, at: value.range, reporting: errors) ? value : nil
    }
}
