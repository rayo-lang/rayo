import RayoCheckedModule
import RayoDiagnostics
import RayoSource
import RayoSyntax

/// The names a function body sees beyond its own locals: the module's own types and functions, and the prelude's
/// functions and types that none of them shadows.
struct Declarations {
    /// Finds the types that signatures and bodies write, among the module's laid out types and the prelude's.
    private let resolver: TypeResolver<NamedTypes>
    /// The functions a call may reach, by name.
    private var functions: [String: Overloads]
    /// The members that each type is declared with, those of the prelude's types among them.
    private(set) var members: [RayoType: DeclaredMembers]
    /// The primary initializer of each struct that can be laid out, the prelude's among them.
    private(set) var primaryInitializers: [StructID: Signature]
    /// The names of the members that extensions of no known type add. Each might be a member of any type, so where a
    /// use of the name finds none in its type that it fits, it reports nothing more.
    private var failedMembersOfUnknownTypes: Set<String> = []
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
        let visible = prelude.functions.filter { isVisible($0.name) }
        functions = Dictionary(grouping: visible, by: \.name).mapValues { Overloads(ofPrelude: $0) }
        failedFunctions = prelude.failedFunctions.filter(isVisible)

        // A use of a name that both a type and another declaration have might mean either.
        failedFunctions.formUnion(resolver.contestedNames)
        self.resolver = resolver
    }

    /// Declares `signature`, a function of the module, unless another of the module's has its name, labels and
    /// parameter types, and returns whether it did. Where another has them, a use of the name might mean either, so the
    /// uses report nothing more.
    mutating func declare(_ signature: Signature) -> Bool {
        let isDeclared = functions[signature.name, default: Overloads(ofPrelude: [])].declare(signature)
        if !isDeclared {
            declareFailedFunction(named: signature.name)
        }
        return isDeclared
    }

    /// Declares `enumCase` as a case of the enum `id`.
    mutating func declare(_ enumCase: consuming CaseMember, of id: consuming StructID) {
        members[.named(.structure(id)), default: DeclaredMembers()].declare(enumCase)
    }

    /// Declares `signature` as the static function `name` of `type`, and returns nil, unless a case or a static
    /// function of the name declared already takes arguments with its labels and parameter types, which it returns.
    mutating func declareStatic(
        _ signature: consuming Signature,
        named name: borrowing String,
        of type: consuming RayoType,
    ) -> Signature? {
        members[type, default: DeclaredMembers()].declareStatic(signature, named: name)
    }

    /// Declares `signature` as the method `name` of `type`, and returns nil, unless a method declared already takes
    /// arguments with its labels and parameter types, which it returns, and which it isn't declared beside, whether or
    /// not the two take `self` alike.
    mutating func declareMethod(
        _ signature: consuming Signature,
        named name: borrowing String,
        of type: consuming RayoType,
    ) -> Signature? {
        members[type, default: DeclaredMembers()].declareMethod(signature, named: name)
    }

    /// Declares `signature` as an initializer of `type`, and returns nil, unless one that the type has already, those
    /// that the compiler gives it included, takes arguments with its labels and parameter types, which it returns.
    mutating func declareInitializer(_ signature: consuming Signature, of type: borrowing RayoType) -> Signature? {
        let given = givenInitializers(of: type)
        return members[copy type, default: DeclaredMembers()].declareInitializer(signature, beside: given)
    }

    /// The primary initializer of `type`, which only a struct that can be laid out has.
    func primaryInitializer(of type: borrowing RayoType) -> Signature? {
        guard case .named(.structure(let id)) = copy type else {
            return nil
        }
        return primaryInitializers[id]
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

    /// Declares `name` as the name of a member of `type` whose declaration failed, so that a use that may mean it
    /// reports nothing more, unless it is `_`, which names nothing.
    mutating func declareFailedMember(named name: consuming String, of type: consuming RayoType) {
        if name != "_" {
            members[type, default: DeclaredMembers()].declareFailed(named: name)
        }
    }

    /// Declares `name` as the name of a member that failed, of a type that isn't known, unless it is `_`, which names
    /// nothing.
    mutating func declareFailedMemberOfUnknownType(named name: consuming String) {
        if name != "_" {
            failedMembersOfUnknownTypes.insert(name)
        }
    }

    /// Whether `type` may have a member called `name` that failed: one declared for it, or one of a type that isn't
    /// known.
    func mayHaveFailedMember(named name: borrowing String, of type: borrowing RayoType) -> Bool {
        failedMembersOfUnknownTypes.contains(copy name) || hasFailedMember(named: name, of: type)
    }

    /// Whether the declaration of a member of `type` called `name` failed.
    func hasFailedMember(named name: borrowing String, of type: borrowing RayoType) -> Bool {
        members[copy type]?.hasFailed(named: name) ?? false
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
        functions[name]?.reachable ?? []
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
        insideBodyOf owner: borrowing RayoType?,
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
