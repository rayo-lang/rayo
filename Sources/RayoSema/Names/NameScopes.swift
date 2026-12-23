import RayoCheckedModule
import RayoDiagnostics
import RayoSource
import RayoSyntax

/// The names a function body sees: its locals and parameters, block by block, the fields of its `self`, the static
/// members of the struct whose body declares it, the module's functions and types, and the prelude's that the module
/// leaves free.
final class NameScopes {
    private let module: ModuleChecker
    /// The struct whose body declares the function, which `Self` names, or nil for a module's function.
    let owner: StructID?
    /// The parameter that holds the body's `self`, whose fields the body names by their bare names, or nil where the
    /// body has no `self`, as a function that is no method has none.
    private(set) var selfParameter: LocalID?
    /// The body's locals, indexed by `LocalID`.
    private(set) var locals: [CheckedLocal] = []
    /// Whether the block that declares each local, or the parameters' scope for a parameter, hasn't ended yet,
    /// indexed by `LocalID`.
    private var localsInScope: [Bool] = []
    /// What each name in scope stands for in the innermost block that declares it.
    private var entries: [String: ScopeEntry] = [:]
    /// The declarations of each enclosing block, innermost last, inside the scope of the function's parameters, each
    /// block's in the order it makes them. A block undoes them when it ends, so a lookup reads one table however deep
    /// blocks nest.
    private var blocks: [[BlockDeclaration]] = [[]]

    /// A name that a block declares, what the block declares it as, and what the name stood for before, which it
    /// stands for again once the block ends.
    private struct BlockDeclaration {
        let name: String
        let declared: ScopeEntry
        let hidden: ScopeEntry?
    }

    init(module: ModuleChecker, insideBodyOf owner: StructID?) {
        self.module = module
        self.owner = owner
    }

    subscript(local: LocalID) -> CheckedLocal {
        locals[local.index]
    }

    /// Starts a block, whose names go out of scope when it ends.
    func enterBlock() {
        blocks.append([])
    }

    /// Ends the innermost block, undoing its declarations, the last first, so each name stands again for what it
    /// stood for before the block.
    func leaveBlock() {
        for declaration in blocks.removeLast().reversed() {
            if case .local(let local) = declaration.declared {
                localsInScope[local.index] = false
            }
            entries[declaration.name] = declaration.hidden
        }
    }

    /// Whether `local` is in scope here: the block that declares it, the parameters' scope for a parameter, hasn't
    /// ended yet.
    func isInScope(_ local: LocalID) -> Bool {
        localsInScope[local.index]
    }

    /// Looks `name`, written at `range`, up in the scopes the body sees, the nearest first, as `use` uses it. A name
    /// that reaches a declaration that failed taints the body.
    func lookUp(_ name: String, at range: SourceLocation, for use: NameUse) -> NameMatch? {
        // Resolve `Self` to the body's struct, and report `self` outside every type.
        if name == Keyword.Self.rawValue {
            return selfType(at: range)
        }
        if name == Keyword.`self`.rawValue, owner == nil {
            return selfOutsideMethod(at: range)
        }

        // Find any other name in the levels that the use picks. A level is searched only where the levels before it
        // lack the name, since most names a body uses are its own locals.
        let inScope = entries[name].map { NameMatch.inScope($0) }
        let found = switch use {
        // A call skips what can't be called, and no local or field can be, so a function or a type wins even over a
        // local whose declaration failed.
        case .call:
            functionMatch(for: name) ?? inScope ?? instanceField(named: name)
        // Any other use finds the nearest declaration, whatever its kind.
        case .ordinary:
            ordinaryMatch(for: name)
        }
        let match = found ?? unreachableInstanceMember(named: name, at: range)

        // Taint the body where the name reaches a declaration that failed.
        if match?.reachesFailedDeclaration == true {
            module.errors.taints.taint()
        }
        return match
    }

    /// What a use of `name` other than a call finds. A local or parameter shadows the fields of `self`, which shadow
    /// the struct's static functions, which shadow the module's functions and types.
    private func ordinaryMatch(for name: String) -> NameMatch? {
        let inScope = entries[name].map { NameMatch.inScope($0) }
        return inScope ?? instanceField(named: name) ?? staticMatch(for: name)
            ?? moduleMatch(for: name, use: .ordinary)
    }

    /// Resolves a bare or parenthesized type name without reporting an error for a value expression.
    func type(namedBy expression: borrowing Expr) -> RayoType? {
        // Only a name can be a type's here.
        guard let identifier = expression.unparenthesized.unqualifiedName else {
            return nil
        }

        // Resolve `Self` to the body's struct.
        let name = identifier.text
        if name == Keyword.Self.rawValue {
            return owner.map { .named(.structure($0)) }
        }

        // Find the module's type or the prelude's, unless a nearer declaration has the name.
        guard entries[name] == nil, instanceField(named: name) == nil, staticMatch(for: name) == nil,
              case .type(let type)? = moduleMatch(for: name, use: .ordinary) else {
            return nil
        }
        return type
    }

    /// The struct that `Self`, written at `range`, names: the one whose body declares the function. Outside every
    /// type's body, it is reported, and names a type that failed.
    private func selfType(at range: SourceLocation) -> NameMatch {
        guard let owner else {
            module.errors.report(.selfOutsideType, at: range)
            return .failed
        }
        return .type(.named(.structure(owner)))
    }

    /// Reports `self`, written at `range` outside every type's body, and gives a failed match.
    private func selfOutsideMethod(at range: SourceLocation) -> NameMatch {
        module.errors.report(.selfOutsideMethod, at: range)
        return .failed
    }

    /// The static functions called `name` of the body's struct, `.failed` where a function or a case of the name failed
    /// in its body, or nil where it has none.
    private func staticMatch(for name: String) -> NameMatch? {
        // A body outside every type has no static functions.
        guard let owner else {
            return nil
        }

        // Find a declaration that failed before the static functions, since a use might have meant it.
        if module.declarations.hasFailedMember(named: name, of: owner) {
            return .failed
        }
        let staticFunctions = module.declarations.staticFunctions(named: name, of: owner)
        return staticFunctions.isEmpty ? nil : .functions(staticFunctions)
    }

    /// The methods called `name` of the body's `self`, or none where the body has no `self`.
    private func methods(named name: String) -> [Signature] {
        guard selfParameter != nil, let owner else {
            return []
        }
        return module.declarations.methods(named: name, of: owner)
    }

    /// What a call of `name` finds among the functions. The methods of the body's `self`, its struct's static
    /// functions and the module's functions of the name are its candidates together, and the module's type of the name
    /// is found where there are none. A function or a case of the name that failed in the struct's body fails the call.
    private func functionMatch(for name: String) -> NameMatch? {
        // Find the struct's static functions. One of the name that failed, or a case that did, might have been the one
        // the call means.
        let staticMatch = staticMatch(for: name)
        if case .failed? = staticMatch {
            return .failed
        }
        let staticFunctions: [Signature] = if case .functions(let found)? = staticMatch {
            found
        } else {
            []
        }

        // Join the struct's functions with the module's, and find the module's type where there are none.
        let moduleMatch = moduleMatch(for: name, use: .call)
        let members = methods(named: name) + staticFunctions
        guard !members.isEmpty else {
            return moduleMatch
        }
        return switch moduleMatch {
        case .functions(let functions)?:
            .functions(members + functions)
        default:
            .functions(members)
        }
    }

    /// Reports `name`, written at `range`, where it names an instance member of the body's struct, or `self`, which
    /// the body of a static function can't reach, and gives a failed match. Gives nil where it names none.
    private func unreachableInstanceMember(named name: String, at range: SourceLocation) -> NameMatch? {
        guard let code = unreachableInstanceMemberError(for: name) else {
            return nil
        }
        module.errors.report(code, at: range)
        return .failed
    }

    /// The error of using `name` in the body of a static function where it names an instance member of the body's
    /// struct, or `self`, and nil where it names neither.
    private func unreachableInstanceMemberError(for name: String) -> ErrorCode? {
        // Only a static function has a struct and no `self`.
        guard let owner, selfParameter == nil else {
            return nil
        }

        // Report `self` itself, which such a function lacks.
        if name == Keyword.`self`.rawValue {
            return .selfInStaticFunction
        }

        // The struct's fields and methods are its instance members.
        let declarations = module.declarations
        let isInstanceMember = declarations.hasField(named: name, of: owner)
            || !declarations.methods(named: name, of: owner).isEmpty
        guard isInstanceMember else {
            return nil
        }
        return .instanceMemberInStaticBody(name: name, type: declarations.typeName(of: .named(.structure(owner))))
    }

    /// The place of the body's `self`, which the source names at `range`, or nil where the body has none.
    func selfPlace(at range: SourceLocation) -> TypedPlace? {
        guard let selfParameter else {
            return nil
        }
        return (CheckedPlace(root: .local(selfParameter, range: range)), self[selfParameter].type)
    }

    /// The local or parameter in scope that `name` names, or nil where none does, without reporting or tainting.
    func local(named name: String) -> LocalID? {
        guard case .local(let local)? = entries[name] else {
            return nil
        }
        return local
    }

    /// Declares the `self` of a method of the struct `owner`, which takes it as `receiver`, as the body's first local,
    /// where the source names the method at `range`.
    func declareSelf(of owner: StructID, takenAs receiver: ParameterConvention, at range: SourceLocation) {
        selfParameter = declare(
            Keyword.`self`.rawValue,
            type: .named(.structure(owner)),
            kind: .parameter(receiver),
            at: range,
        )
    }

    /// Declares `name` in the innermost block as a new local of `type`, or, when `type` is nil or the name is
    /// declared already, as a failed declaration, whose uses report nothing more.
    func declare(_ name: String, type: RayoType?, kind: LocalKind, at range: SourceLocation) -> LocalID? {
        // A name declared already in scope is reported, and its new declaration fails.
        guard !isDeclared(name, reportingRedeclarationAt: range) else {
            declareFailed(name)
            return nil
        }
        // A declaration whose type isn't known fails too; what left it without one was reported.
        guard let type else {
            declareFailed(name)
            return nil
        }

        // Add the local to the body's, under its name in the innermost block.
        let local = LocalID(index: locals.count)
        locals.append(CheckedLocal(name: name, type: type, kind: kind, range: range))
        localsInScope.append(true)
        declareInInnermostBlock(name, as: .local(local))
        return local
    }

    /// Declares `name` in the innermost block as a new local of `kind` for a value of `type`, which the source gives
    /// at `typeRange`. A type too large for the stack is reported there, and the declaration fails.
    func declare(
        _ name: borrowing String,
        holding type: consuming RayoType,
        givenAt typeRange: borrowing SourceLocation,
        kind: consuming LocalKind,
        at range: consuming SourceLocation,
    ) -> LocalID? {
        // Check the type before the name, so its error comes first where both are wrong.
        let fits = module.declarations.fitsOnStack(copy type, at: copy typeRange, reporting: module.errors)

        // Declare the name as failed where the type doesn't fit, so its uses report nothing more.
        return declare(copy name, type: fits ? type : nil, kind: kind, at: range)
    }

    /// Declares `name` in the innermost block as `entry`, hiding what it stood for until the block ends.
    private func declareInInnermostBlock(_ name: String, as entry: ScopeEntry) {
        blocks[blocks.count - 1].append(BlockDeclaration(name: name, declared: entry, hidden: entries[name]))
        entries[name] = entry
    }

    /// The field of `self` called `name`, or nil where the body has no `self` or its type has no such field. A field
    /// is the one instance member a struct has.
    private func instanceField(named name: String) -> NameMatch? {
        guard let selfParameter,
              case .field(let index, let field)? = module.declarations.member(named: name, of: self[selfParameter].type)
        else {
            return nil
        }
        return .instanceField(selfParameter: selfParameter, index: index, field)
    }

    /// The module's functions or type called `name` that `use` finds, or the prelude's type or `ptr(to:)` of the name
    /// where the module has neither, nil when there is none. Where both have the name, a call finds the functions, and
    /// any other use the kind the name belongs to.
    private func moduleMatch(for name: String, use: NameUse) -> NameMatch? {
        let declarations = module.declarations
        let functions = declarations.functions(named: name)
        let declaredFunctions = functions.isEmpty ? nil : NameMatch.functions(functions)
        let declaredType = declarations.types.type(named: name).map(NameMatch.type)
        let functionMatch = match(declaredFunctions, unlessFailed: declarations.hasFailedFunction(named: name))
        let typeMatch = match(declaredType, unlessFailed: declarations.types.hasFailed(named: name))

        // A call finds the functions, so a function whose name a type took still answers its calls; any other use
        // finds the type first where the type declares the name first.
        let findsTypeFirst = use == .ordinary && module.declarations.kind(of: name) == .type
        let moduleMatch = findsTypeFirst ? typeMatch ?? functionMatch : functionMatch ?? typeMatch
        return moduleMatch ?? declarations.preludeType(named: name).map(NameMatch.type)
            ?? (declarations.reachesAddressBuiltin(named: name) ? .addressBuiltin : nil)
    }

    /// What a name finds among the module's declarations of one kind: `declared`, what it names of that kind, or
    /// `.failed` where `hasFailed` says a declaration of that kind and name failed. The failed declaration might have
    /// been the one the use means, so the name reaches it in place of any other of its kind.
    private func match(_ declared: NameMatch?, unlessFailed hasFailed: Bool) -> NameMatch? {
        hasFailed ? .failed : declared
    }

    /// Declares `name` in the innermost block as a failed declaration, whose uses report nothing more.
    func declareFailed(_ name: String) {
        declareInInnermostBlock(name, as: .failed(holdsName: true))
    }

    /// Where nothing declares `name`, makes its uses in the innermost block report nothing more. The name stays free
    /// for a local.
    func silenceIfUndeclared(_ name: String) {
        guard ordinaryMatch(for: name) == nil, unreachableInstanceMemberError(for: name) == nil else {
            return
        }
        declareInInnermostBlock(name, as: .failed(holdsName: false))
    }

    /// Whether `name` already names a local or a parameter, even one whose declaration failed, reporting it when it
    /// does.
    func isDeclared(_ name: String, reportingRedeclarationAt range: SourceLocation) -> Bool {
        // A name in no enclosing block is free, even where a function has it.
        switch entries[name] {
        case nil,
            .failed(holdsName: false):
            return false
        case .local,
            .failed(holdsName: true):
            break
        }

        // Any other name is taken.
        module.errors.report(.alreadyDeclared(name: name), at: range)
        return true
    }
}
