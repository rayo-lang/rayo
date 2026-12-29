import RayoCheckedModule
import RayoSource

/// Opens and leaves scopes, and has them hold what ends with them. Every way out of a scope ends what it holds, so
/// code that leaves several, such as a `return`, ends what each of them holds, the innermost first.
extension FunctionLowering {
    /// Lowers what `body` does in a scope of its own of `kind`, which begins and ends where lowering stands.
    mutating func inScope<Result>(_ kind: consuming Scope.Kind, _ body: (inout FunctionLowering) -> Result) -> Result {
        openScope(kind)
        let result = body(&self)
        closeScope()
        return result
    }

    /// Opens a scope of `kind`, which begins in the current block.
    mutating func openScope(_ kind: consuming Scope.Kind) {
        scopes.append(Scope(kind: kind, start: builder.current))
    }

    /// Has the innermost scope, a block whose statements are lowered, hold the temporaries of the expression that it
    /// ends in, as it holds its locals.
    mutating func startLastExpression() {
        scopes[scopes.count - 1].kind = .statement
    }

    /// Leaves the innermost scope and goes on after it.
    mutating func closeScope() {
        endHeldValues(downTo: scopes.count - 1)
        scopes.removeLast()
    }

    /// Leaves the innermost scope and goes on after it with `operand`, the value of `expr`. A value that the scope may
    /// change or end as it is left is taken out of the way before.
    mutating func closeScope(giving operand: consuming Operand, of expr: borrowing CheckedExpr) -> Operand {
        // What the value moves to belongs to the statement around the scope.
        scopes[scopes.count - 1].kind = .block
        let given = outliving(operand, of: expr)
        closeScope()
        return given
    }

    /// Goes on to `target` and ends the scopes that end before it.
    mutating func jump(to target: consuming JumpTarget) {
        endHeldValues(downTo: target.scopeCount)
        leave(with: .goto(target.block))
    }

    /// Where a jump to `block` goes, where the scopes open now stay open.
    func jumpTarget(_ block: consuming BlockID) -> JumpTarget {
        JumpTarget(block: block, scopeCount: scopes.count)
    }

    /// Ends the current block with `terminator`, which jumps away from it, and goes on in a block of its own that no
    /// path reaches, where the code after the jump is lowered.
    mutating func leave(with terminator: consuming Terminator) {
        let unreached = builder.newBlock()
        builder.end(with: terminator, continuingIn: unreached)
    }

    /// Whether some open scope holds anything, which leaving the function then ends.
    var holdsValues: Bool {
        scopes.contains { !$0.held.isEmpty }
    }

    /// Whether the innermost scope holds anything.
    private var innermostHoldsValues: Bool {
        !scopes[scopes.count - 1].held.isEmpty
    }

    /// Has the innermost scope hold `value`.
    mutating func hold(_ value: consuming HeldValue) {
        scopes[scopes.count - 1].held.append(value)
    }

    /// Has the innermost scope own the value of `local`, which the source declares at `range`, where there is something
    /// to destroy in it. A reference owns no value.
    mutating func own(_ local: consuming LocalID, at range: consuming SourceLocation) {
        let declared = builder.local(local)
        guard !declared.isReference, types.needsDestroying(declared.type) else {
            return
        }

        // The `self` of a `deinit` that is running keeps only its parts to destroy.
        let extent: Destruction.Extent = declared.kind == .deinitSelf ? .parts : .value
        hold(.owned(Destruction(of: Place(root: .local(local)), extent: extent, at: range)))
    }

    /// Has the parameters that own their arguments held until the function returns, `self` first among them.
    mutating func ownParameters() {
        for index in 0..<builder.localCount {
            let id = LocalID(index: index)
            if case .source(_, let kind, _, let range) = builder.local(id), kind.parameterConvention == .owned {
                own(id, at: range)
            }
        }
    }

    /// Destroys what `local` still holds, which the source writes at `range`.
    mutating func destroy(_ local: consuming LocalID, at range: consuming SourceLocation) {
        builder.emit(.destroy(Destruction(of: Place(root: .local(local)), at: range)))
    }

    /// Adds a temporary for a value of `type`, which the source writes at `range`, and has `compute` store the value
    /// there. `reference`, where given, is the one that will name the temporary or a part of it.
    ///
    /// Where there is something to destroy in the value, a scope holds the temporary from then on: the one that
    /// declares the reference, or the one at index `scope`, or otherwise the statement around it. So it is destroyed
    /// before the temporaries that `compute` makes. Only some paths may give it a value, so its life starts where that
    /// scope begins.
    mutating func newTemporary(
        _ type: consuming RayoType,
        at range: consuming SourceLocation,
        endingWith scope: consuming Int? = nil,
        namedBy reference: consuming LocalID? = nil,
        compute: (inout FunctionLowering, consuming Destination) -> Void,
    ) -> LocalID {
        // Any other value ends unseen.
        guard types.needsDestroying(type) else {
            let temporary = builder.newTemporary(type, namedBy: reference)
            compute(&self, Destination(Place(root: .local(temporary)), at: range))
            return temporary
        }

        // Start its life in its scope, and compute its value.
        let scope = reference.map { self.scope(declaring: $0) } ?? scope ?? innermostStatement
        let temporary = builder.newTemporary(type, startingIn: scopes[scope].start)
        let place = Place(root: .local(temporary))
        compute(&self, Destination(copy place, at: copy range))

        // Hold it from here on.
        scopes[scope].held.append(.owned(Destruction(of: place, at: range)))
        return temporary
    }

    /// Notes that the innermost scope declares `reference`, so a temporary that it names ends with that scope.
    mutating func noteDeclaration(of reference: borrowing LocalID) {
        referenceScopes[copy reference] = scopes.count - 1
    }

    /// Adds a temporary that refers to a place of `type`, which a branch lends. A temporary that it names ends with the
    /// statement, or with what `reference` names, where that will name the place or a part of it.
    mutating func newReference(
        to type: consuming RayoType,
        namedBy reference: consuming LocalID?,
    ) -> LocalID {
        let lent = builder.newReference(to: type, namedBy: copy reference)
        referenceScopes[lent] = reference.map { scope(declaring: $0) } ?? innermostStatement
        return lent
    }

    /// Adds a temporary that refers to a place of `type`, whose value a branch gives up. A temporary that it names ends
    /// with the statement.
    mutating func newTakenReference(to type: consuming RayoType) -> LocalID {
        let taken = builder.newTakenReference(to: type)
        referenceScopes[taken] = innermostStatement
        return taken
    }

    /// Keeps each subject that a scope holds in use here without reading it, since names for its parts may be borrowed
    /// for change.
    mutating func keepSubjectsInUse() {
        for subject in scopes.flatMap(\.held).compactMap(\.subject) {
            builder.emit(.keepInUse(subject))
        }
    }

    /// The statement that reads `place`, the subject of a match or a loop, and drops what it reads. The subject must
    /// then hold a value, and a borrow of it lasts until there.
    func keepingAlive(_ place: consuming Place, at range: consuming SourceLocation) -> Statement {
        .compute(destination: nil, value: .operand(.read(place, at: copy range)), range: range)
    }

    /// Ends what every scope but the first `count` holds, the last held first, where a path leaves those scopes.
    mutating func endHeldValues(downTo count: consuming Int) {
        for statement in statementsEndingHeldValues(downTo: count) {
            builder.emit(statement)
        }
    }

    /// The statements that end what every scope but the first `count` holds, the last held first.
    func statementsEndingHeldValues(downTo count: consuming Int) -> [Statement] {
        scopes.dropFirst(count).reversed().flatMap { $0.held.reversed() }.map { held in
            switch held {
            // A place is borrowed until here, and the borrows of its parts have ended by then.
            case .place(let place, let range):
                keepingAlive(place, at: range)
            case .remaining(let elements, let range):
                .drop(elements, at: range)
            case .owned(let destruction):
                .destroy(destruction)
            }
        }
    }

    /// `operand`, the value of `expr`, as code after the innermost scope finds it.
    private mutating func outliving(_ operand: consuming Operand, of expr: borrowing CheckedExpr) -> Operand {
        // A scope that holds nothing leaves every place as it is.
        guard innermostHoldsValues else {
            return operand
        }

        switch operand {
        case .constant:
            return operand
        // A value that the scope holds moves out before the scope ends. Any other stays in its place until the
        // operation that takes it.
        case .move(let place, _):
            guard let local = place.local, innermostScopeOwns(local) else {
                return operand
            }
            return readNow(operand, of: expr.type, at: expr.range)
        // A lent place keeps its value and outlives the scope, and nothing else reaches a temporary. Any other may
        // change as the scope ends.
        case .read:
            guard !expr.lendsPlace, !readsTemporary(operand) else {
                return operand
            }
            return readNow(operand, of: expr.type, at: expr.range)
        }
    }

    /// Whether the innermost scope destroys what `local` holds.
    private func innermostScopeOwns(_ local: borrowing LocalID) -> Bool {
        scopes[scopes.count - 1].held.contains { [local = copy local] held in
            guard case .owned(let destruction) = held else {
                return false
            }
            return destruction.place.local == local
        }
    }

    /// The scope of the innermost statement around the code being lowered, by its index.
    var innermostStatement: Int {
        guard let index = scopes.lastIndex(where: { $0.kind == .statement }) else {
            preconditionFailure("a statement computes every value")
        }
        return index
    }

    /// The scope that declares `reference`, by its index.
    private func scope(declaring reference: borrowing LocalID) -> Int {
        guard let scope = referenceScopes[reference] else {
            preconditionFailure("a reference is declared before it is given a place")
        }
        return scope
    }
}
