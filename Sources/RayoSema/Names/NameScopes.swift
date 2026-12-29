import RayoCheckedModule
import RayoDiagnostics
import RayoSource
import RayoSyntax

/// The names a function body sees: its locals and parameters, block by block, the fields of its `self`, the static
/// members of the struct whose body declares it, the module's functions and types, and the prelude's that the module
/// leaves free.
final class NameScopes {
    private let module: DeclaredModule
    private let errors: BodyErrors
    /// The struct whose body declares the function, which `Self` names, or nil for a module's function.
    let owner: StructID?
    /// The parameter that holds the body's `self`, whose fields the body names by their bare names, or nil where the
    /// body has no `self`, as a function that is no method has none.
    private(set) var selfParameter: LocalID?
    /// The body's locals, indexed by `LocalID`.
    private(set) var locals: [CheckedLocal] = []
    /// What a statement lends with `&` to each local that names a part of it.
    private var sharedSubjects: [LocalID: SharedSubject] = [:]
    /// What keeps the value whole that each local names a part of, where a statement owns the value.
    private var keepers: [LocalID: SubjectKeeper] = [:]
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

    init(module: consuming DeclaredModule, errors: consuming BodyErrors, insideBodyOf owner: consuming StructID?) {
        self.module = module
        self.errors = errors
        self.owner = owner
    }

    subscript(local: LocalID) -> CheckedLocal {
        locals[local.index]
    }

    /// The locals and parameters that some name in scope stands for, in the order the body declares them.
    var localsInScope: [LocalID] {
        entries.values.compactMap { entry in
            guard case .local(let local) = entry else {
                return nil
            }
            return local
        }
        .sorted()
    }

    /// Notes that `local` names a part of `subject`.
    func noteSubject(_ subject: consuming SharedSubject, lentTo local: consuming LocalID) {
        sharedSubjects[local] = subject
    }

    /// What a statement lends with `&` to `local`, which names a part of it, or nil for any other local.
    func sharedSubject(lentTo local: borrowing LocalID) -> SharedSubject? {
        sharedSubjects[copy local]
    }

    /// Notes that `keeper` keeps whole the value that `local` names a part of.
    func noteKeeper(_ keeper: consuming SubjectKeeper, ofPartIn local: consuming LocalID) {
        keepers[local] = keeper
    }

    /// What keeps the value whole that `local` names a part of, or nil for any other local, one that names a part of
    /// what a statement borrows included.
    func keeper(ofPartIn local: borrowing LocalID) -> SubjectKeeper? {
        keepers[copy local]
    }

    /// Starts a block, whose names go out of scope when it ends.
    func enterBlock() {
        blocks.append([])
    }

    /// Ends the innermost block, undoing its declarations, the last first, so each name stands again for what it
    /// stood for before the block.
    func leaveBlock() {
        for declaration in blocks.removeLast().reversed() {
            entries[declaration.name] = declaration.hidden
        }
    }

    /// Looks `name`, written at `range`, up in the scopes the body sees, the nearest first, as `use` uses it. A name
    /// that reaches a declaration that failed taints the body.
    func lookUp(
        _ name: borrowing String,
        at range: borrowing SourceLocation,
        for use: borrowing NameUse,
    ) -> NameMatch? {
        // Resolve `Self` to the body's struct, and report `self` outside every type.
        let name = copy name
        if name == Keyword.Self.rawValue {
            return selfType(at: copy range)
        }
        if name == Keyword.`self`.rawValue, owner == nil {
            return selfOutsideMethod(at: copy range)
        }

        // Find any other name in the levels that the use picks.
        let found = match(for: name, use: use)

        // Where nothing else has the name, it may be an instance member that the use can't have.
        let unusable = found == nil ? unusableMember(named: name, for: use) : nil
        if let error = unusable?.error {
            errors.report(error, at: copy range)
        }

        // Taint the body where the name reaches a declaration that failed.
        let match = found ?? unusable?.match
        if match?.reachesFailedDeclaration == true {
            errors.taint()
        }
        return match
    }

    /// The part of a local that a bare `name` stands for where `use` uses it, without reporting or tainting: the local
    /// it names, the field of `self` it names, or the whole of `self` for a method called on it. Gives nil where the
    /// name reaches no local.
    func localPart(namedBy name: String, for use: NameUse) -> LocalPart? {
        switch match(for: name, use: use) {
        case .inScope(.local(let local))?:
            LocalPart(local: local)
        case .instanceField(let selfParameter, _, let field)?:
            LocalPart(local: selfParameter, fields: [field.name])
        // The call may choose a method where one is among the functions.
        case .functions(let candidates)? where candidates.functions.contains { $0.namespace.receiver != nil }:
            selfParameter.map { LocalPart(local: $0) }
        // The declaration that failed may have been a member's.
        case .failed?:
            selfParameter.map { LocalPart(local: $0) }
        case .inScope(.failed)?,
            .functions?,
            .method?,
            .type?,
            .addressBuiltin?,
            nil:
            nil
        }
    }

    /// What `name` finds in the levels that `use` picks, or nil where none of them has it. A level is searched only
    /// where the levels before it lack the name, since most names a body uses are its own locals.
    private func match(for name: String, use: NameUse) -> NameMatch? {
        switch use {
        // A call skips what can't be called, and no local or field can be, so a function or a type wins even over a
        // local whose declaration failed.
        case .call:
            functionMatch(for: name)
                ?? entries[name].map { NameMatch.inScope($0) }
                ?? instanceField(named: name)
        // Any other use finds the nearest declaration, whatever its kind.
        case .ordinary:
            ordinaryMatch(for: name)
        }
    }

    /// What a use of `name` other than a call finds. A local or parameter shadows the fields of `self`, which shadow
    /// the struct's cases and static functions, which shadow the module's functions and types. Such a use skips the
    /// methods of `self`, since a method is no value.
    private func ordinaryMatch(for name: String) -> NameMatch? {
        let inScope = entries[name].map { NameMatch.inScope($0) }
        return inScope ?? instanceField(named: name) ?? staticMatch(for: name) ?? moduleMatch(for: name, use: .ordinary)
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
        guard !isDeclaredInBodyOrType(name), case .type(let type)? = moduleMatch(for: name, use: .ordinary) else {
            return nil
        }
        return type
    }

    /// Whether a bare or parenthesized name is one of the module's whose declaration failed, which was reported there.
    func isFailedName(_ expression: borrowing Expr) -> Bool {
        // Look only for a name that no nearer declaration has.
        guard let name = expression.unparenthesized.unqualifiedName?.text, !isDeclaredInBodyOrType(name) else {
            return false
        }

        // Find what the module declares of the name.
        return moduleMatch(for: name, use: .ordinary)?.reachesFailedDeclaration ?? false
    }

    /// Whether a use of `name` that calls nothing finds it in the body, or in the body's struct, before the module.
    private func isDeclaredInBodyOrType(_ name: borrowing String) -> Bool {
        entries[copy name] != nil || instanceField(named: name) != nil || staticMatch(for: name) != nil
    }

    /// The struct that `Self`, written at `range`, names: the one whose body declares the function. Outside every
    /// type's body, it is reported, and names a type that failed.
    private func selfType(at range: SourceLocation) -> NameMatch {
        guard let owner else {
            errors.report(.selfOutsideType, at: range)
            return .failed
        }
        return .type(.named(.structure(owner)))
    }

    /// Reports `self`, written at `range` outside every type's body, and gives a failed match.
    private func selfOutsideMethod(at range: SourceLocation) -> NameMatch {
        errors.report(.selfOutsideMethod, at: range)
        return .failed
    }

    /// The case and the static functions called `name` of the body's struct, `.failed` where a member of the name
    /// failed in its body, or nil where it has none.
    private func staticMatch(for name: borrowing String) -> NameMatch? {
        // A body outside every type has no static functions.
        guard let owner else {
            return nil
        }

        // Tell what the name stands for in the body's struct.
        return switch module.declarations.typeMember(named: name, of: .named(.structure(owner))) {
        case .statics(let statics)?:
            .functions(statics.candidates)
        case .failed?:
            .failed
        // A call names an initializer through its type.
        case .initializers?,
            nil:
            nil
        }
    }

    /// What a call of `name` finds among the functions. The methods of the body's `self`, its struct's static
    /// functions and the module's functions of the name are its candidates together, and the module's type of the name
    /// is found where there are none. A member of the name that failed in the struct's body fails the call.
    private func functionMatch(for name: String) -> NameMatch? {
        // Find the methods of the body's `self`. A declaration that failed might have been the one the call means.
        var functions: [Signature] = []
        if let selfParameter {
            switch module.declarations.instanceMember(named: name, of: self[selfParameter].type, for: .call) {
            case .methods(let methods)?:
                functions = methods
            case .failed?:
                return .failed
            // A property can't be called.
            case .field?,
                .count?,
                .pointee?,
                .pointerMethod?,
                nil:
                break
            }
        }

        // Add the static functions of its struct.
        var shareNameWithEmptyCase = false
        switch staticMatch(for: name) {
        case .functions(let statics)?:
            functions += statics.functions
            shareNameWithEmptyCase = statics.shareNameWithEmptyCase
        case .failed?:
            return .failed
        default:
            break
        }

        // Add the module's functions, or find its type of the name where there are no functions.
        let moduleMatch = moduleMatch(for: name, use: .call)
        if case .functions(let found)? = moduleMatch {
            functions += found.functions
        } else if functions.isEmpty, let moduleMatch {
            return moduleMatch
        }
        guard !functions.isEmpty || shareNameWithEmptyCase else {
            return nil
        }
        return .functions(CallCandidates(functions, sharingNameWithEmptyCase: shareNameWithEmptyCase))
    }

    /// What `name` finds where only an instance member of the body's struct has it, and `use` can't have that member:
    /// a method that isn't called, or, in the body of a static function, any member or `self`. A method that isn't
    /// called comes without an error, which its use reports.
    private func unusableMember(
        named name: borrowing String,
        for use: borrowing NameUse,
    ) -> (match: NameMatch, error: ErrorCode?)? {
        // A body outside every type has no instance members.
        guard let owner else {
            return nil
        }

        // Only the body of a static function finds no `self` before.
        if copy name == Keyword.`self`.rawValue {
            return (.failed, .selfInStaticFunction)
        }

        // Find the member that a value of the struct has.
        let type = RayoType.named(.structure(owner))
        let typeName = module.declarations.typeName(of: type)
        let unreachable = ErrorCode.instanceMemberInStaticBody(name: copy name, type: typeName)
        switch module.declarations.instanceMember(named: name, of: type, for: use) {
        case .field?:
            return (.failed, unreachable)
        // A method that isn't called is no value anywhere.
        case .methods?:
            return copy use == .call ? (.failed, unreachable) : (.method(of: typeName), nil)
        case .failed?:
            return (.failed, nil)
        case .count?,
            .pointee?,
            .pointerMethod?,
            nil:
            return nil
        }
    }

    /// The place of the body's `self`, which the source names at `range`, or nil where the body has none.
    func selfPlace(at range: SourceLocation) -> TypedPlace? {
        guard let selfParameter else {
            return nil
        }
        return (CheckedPlace(root: .local(selfParameter, range: range)), self[selfParameter].type)
    }

    /// Declares the `self` of a method or the `deinit` of the struct `owner` as the body's first local, a parameter of
    /// `kind`, where the source names the method or writes `deinit` at `range`.
    func declareSelf(of owner: StructID, as kind: LocalKind, at range: SourceLocation) {
        selfParameter = declare(
            Keyword.`self`.rawValue,
            type: .named(.structure(owner)),
            kind: kind,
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
        let local = add(CheckedLocal(name: name, type: type, kind: kind, range: range))
        declareInInnermostBlock(name, as: .local(local))
        return local
    }

    /// Adds a hidden local of `type` and `kind` to the body, which holds the subject that the source writes at `range`.
    /// It has no name, so no lookup finds it and no error can name it.
    func addHidden(
        _ type: consuming RayoType,
        kind: consuming LocalKind,
        at range: consuming SourceLocation,
    ) -> LocalID {
        add(CheckedLocal(name: nil, type: type, kind: kind, range: range))
    }

    /// Adds `local` to the body's locals, and returns its number.
    private func add(_ local: consuming CheckedLocal) -> LocalID {
        locals.append(local)
        return LocalID(index: locals.count - 1)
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
        let fits = module.declarations.fitsOnStack(copy type, at: copy typeRange, reporting: errors)

        // Declare the name as failed where the type doesn't fit, so its uses report nothing more.
        return declare(copy name, type: fits ? type : nil, kind: kind, at: range)
    }

    /// Declares `name` in the innermost block as `entry`, hiding what it stood for until the block ends.
    private func declareInInnermostBlock(_ name: String, as entry: ScopeEntry) {
        blocks[blocks.count - 1].append(BlockDeclaration(name: name, declared: entry, hidden: entries[name]))
        entries[name] = entry
    }

    /// The field of `self` called `name`, or nil where the body has no `self` or its type has no such field.
    private func instanceField(named name: borrowing String) -> NameMatch? {
        // Look in the type of the body's `self`.
        guard let selfParameter,
              case .field(let index, let field)? = module.declarations.instanceMember(
                  named: name,
                  of: self[selfParameter].type,
                  for: .ordinary,
              ) else {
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
        let declaredFunctions = functions.isEmpty ? nil : NameMatch.functions(CallCandidates(functions))
        let declaredType = declarations.types.type(named: name).map(NameMatch.type)
        let functionMatch = match(declaredFunctions, unlessFailed: declarations.hasFailedFunction(named: name))
        let typeMatch = match(declaredType, unlessFailed: declarations.types.hasFailed(named: name))

        // Both have the name only where a `static if` that failed declares one of them, or where the two contest the
        // name, and both fail. A call finds the functions first, and any other use the kind the name belongs to.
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
        guard ordinaryMatch(for: name) == nil, unusableMember(named: name, for: .ordinary) == nil else {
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
        errors.report(.alreadyDeclared(name: name), at: range)
        return true
    }
}
