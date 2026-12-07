import RayoCheckedProgram
import RayoDiagnostics
import RayoSource

/// The names a function body sees: its locals and parameters, block by block, the fields of its `self`, the module's
/// functions and types, and the prelude's that the module leaves free.
final class NameScopes {
    private let file: FileChecker
    /// The parameter that holds the body's `self`, whose fields the body names by their bare names, or nil where the
    /// body has no `self`. A free function's body has none.
    private let selfParameter: LocalID? = nil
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

    init(file: FileChecker) {
        self.file = file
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
            if case .local(let local) = declaration.declared { localsInScope[local.index] = false }
            entries[declaration.name] = declaration.hidden
        }
    }

    /// Whether `local` is in scope here: the block that declares it, the parameters' scope for a parameter, hasn't
    /// ended yet.
    func isInScope(_ local: LocalID) -> Bool {
        localsInScope[local.index]
    }

    /// Looks `name` up among the body's locals and parameters, innermost block first, among the fields of its
    /// `self`, and among the module's functions and types. A call gets the module's functions or type where it has
    /// either; any other use takes the first of the three levels that has the name. A name that reaches a declaration
    /// that failed taints the body.
    func lookUp(_ name: String, for use: NameUse) -> NameMatch? {
        // The use picks among the levels, and a level is searched only where the levels before it lack the name, since
        // most names a body uses are its own locals.
        let inScope = entries[name].map { NameMatch.inScope($0) }
        let match = switch use {
        // A call skips what can't be called, and no local or field can be, so a function or a type wins even over a
        // local whose declaration failed.
        case .call: moduleMatch(for: name, use: use) ?? inScope ?? instanceField(named: name)
        // A local or parameter shadows the fields of `self`, and both shadow the module's functions and types.
        case .ordinary: inScope ?? instanceField(named: name) ?? moduleMatch(for: name, use: use)
        }

        if match?.reachesFailedDeclaration == true { file.errors.taints.taint() }
        return match
    }

    /// The local or parameter in scope that `name` names, or nil where none does, without reporting or tainting.
    func local(named name: String) -> LocalID? {
        guard case .local(let local)? = entries[name] else { return nil }
        return local
    }

    /// Declares `name` in the innermost block as a new local of `type`, or, when `type` is nil or the name is
    /// declared already, as a failed declaration, whose uses report nothing more.
    func declare(_ name: String, type: RayoType?, kind: LocalKind, at range: SourceRange) -> LocalID? {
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

    /// Declares `name` in the innermost block as `entry`, hiding what it stood for until the block ends.
    private func declareInInnermostBlock(_ name: String, as entry: ScopeEntry) {
        blocks[blocks.count - 1].append(BlockDeclaration(name: name, declared: entry, hidden: entries[name]))
        entries[name] = entry
    }

    /// The field of `self` called `name`, or nil where the body has no `self` or its type has no such field. A field
    /// is the one instance member a struct has.
    private func instanceField(named name: String) -> NameMatch? {
        guard let selfParameter,
              case .field(let index, let field)? = file.declarations.member(named: name, of: self[selfParameter].type)
        else { return nil }
        return .instanceField(selfParameter: selfParameter, index: index, field)
    }

    /// The module's functions or type called `name` that `use` finds, or the prelude's type or `ptr(to:)` of the name
    /// where the module has neither, nil when there is none. Where both have the name, a call finds the functions, and
    /// any other use the kind the name belongs to.
    private func moduleMatch(for name: String, use: NameUse) -> NameMatch? {
        let declarations = file.declarations
        let functions = declarations.functions(named: name)
        let declaredFunctions = functions.isEmpty ? nil : NameMatch.functions(functions)
        let declaredType = declarations.types.type(named: name).map(NameMatch.type)
        let functionMatch = match(declaredFunctions, unlessFailed: declarations.hasFailedFunction(named: name))
        let typeMatch = match(declaredType, unlessFailed: declarations.types.hasFailed(named: name))

        // A call finds the functions, so a function whose name a type took still answers its calls; any other use
        // finds the type first where the type declares the name first.
        let findsTypeFirst = use == .ordinary && file.declarations.kind(of: name) == .type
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
        declareInInnermostBlock(name, as: .failed)
    }

    /// Whether `name` already names a local or a parameter, even one whose declaration failed, reporting it when it
    /// does.
    private func isDeclared(_ name: String, reportingRedeclarationAt range: SourceRange) -> Bool {
        // A name in no enclosing block is free, even where a function has it.
        guard entries[name] != nil else { return false }
        file.errors.report(.alreadyDeclared(name: name), at: range)
        return true
    }
}
