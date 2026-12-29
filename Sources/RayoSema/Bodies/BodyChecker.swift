import RayoCheckedModule
import RayoDiagnostics
import RayoSource
import RayoSyntax

/// Checks a function body's statements, block by block, and the loops and returns among them.
struct BodyChecker {
    private let expressions: ExpressionChecker

    /// A checker of `body`, of the function that `signature` declares, with the function's `self` and its parameters as
    /// its first locals, reporting what in them can't be declared to `errors`, the body's own. `functions` checks the
    /// bodies of the module's functions, for the calls in this one.
    init(
        functions: consuming FunctionChecker,
        body: consuming WrittenBody,
        declaredAs signature: consuming Signature,
        reporting errors: borrowing BodyErrors,
    ) {
        // Give the body names and a reachability of its own, which every checker it builds shares.
        let names = NameScopes(
            module: functions.module,
            errors: copy errors,
            insideBodyOf: signature.namespace.owningStruct,
        )
        let expressions = ExpressionChecker(
            functions: functions,
            errors: copy errors,
            names: names,
            reachability: Reachability(target: functions.module.target),
            jumps: JumpTargets(result: signature.result),
            unsafeOperations: UnsafeOperations(),
            enclosingUnsafe: nil,
        )
        self.init(expressions: expressions)

        // Declare the function's `self`, then the parameters, in the scope around the body's blocks.
        if let owner = signature.namespace.owningStruct, let kind = signature.namespace.selfKind {
            names.declareSelf(of: owner, as: kind, at: body.nameRange)
        }
        bindingChecker.declare(body.parameters, declaredAs: signature.parameters)
    }

    /// The statement that uses the `self` of a `consuming` method or a `deinit` as its body begins, which takes nothing
    /// from it. The declaration says that the body ends the value, so one that never reads `self` still uses it. Any
    /// other body has none.
    var receiverUse: [CheckedStmt] {
        let names = expressions.names
        guard let selfParameter = names.selfParameter, names[selfParameter].kind.parameterConvention == .owned else {
            return []
        }
        let local = names[selfParameter]
        let place = CheckedPlace(root: .local(selfParameter, range: local.range))
        return [.expression(CheckedExpr(kind: .place(place, .lend), type: local.type, range: local.range))]
    }

    /// A checker of statements whose expressions `expressions` checks.
    init(expressions: ExpressionChecker) {
        self.expressions = expressions
    }

    /// The body's locals, indexed by `LocalID`, its parameters first.
    var locals: [CheckedLocal] { expressions.names.locals }

    /// Follows the body's runs, and keeps what it works out for every checker of the body.
    var reachability: Reachability { expressions.reachability }

    private var errors: BodyErrors { expressions.errors }
    private var declarations: Declarations { expressions.module.declarations }
    private var jumps: JumpTargets { expressions.jumps }
    private var bindingChecker: BindingChecker { BindingChecker(expressions: expressions) }
    private var assignmentChecker: AssignmentChecker { AssignmentChecker(expressions: expressions) }

    /// Checks `block`'s statements in a scope of their own.
    func check(_ block: Block) -> [CheckedStmt] {
        expressions.names.enterBlock()
        defer { expressions.names.leaveBlock() }
        return check(block.statements[...])
    }

    /// Checks `statements` in the innermost scope, and gives the checked statements, without those that fail.
    func check(_ statements: ArraySlice<Stmt>) -> [CheckedStmt] {
        kept(statements.flatMap { check($0) })
    }

    /// The statements of a body whose single expression checks to `returned`: a return of its value, or none where
    /// it failed.
    func statements(returning returned: CheckedExpr?) -> [CheckedStmt] {
        kept([returned.map { .returnStmt($0) }])
    }

    /// `checked`, without the statements that failed, which only a tainted body leaves out.
    private func kept(_ checked: borrowing [CheckedStmt?]) -> [CheckedStmt] {
        // A body missing a statement has lost its meaning, so it must be tainted, which keeps it out of the checked
        // program. If a check failed without tainting the body, lowering would get a body with a statement missing
        // and compile it as if it were whole.
        let kept = checked.compactMap { $0 }
        precondition(
            kept.count == checked.count || errors.isTainted,
            "a statement whose check fails is left out only of a tainted body",
        )
        return kept
    }

    /// Checks `expr` as the value the function returns.
    func returned(_ expr: Expr) -> CheckedExpr? {
        switch jumps.result {
        case .type(let type),
            .tooLargeForStack(let type):
            expressions.check(expr, expecting: type, at: .returned)
        // The value gives the function its result type, so it settles to one of its own.
        case .givenByBody:
            expressions.check(expr, at: .returned)
        case .failed:
            returnedAsFailedType(expr)
        }
    }

    /// Reports the mistakes in `expr`, which a function returns whose written result type failed. The type was reported
    /// there, and leaves the value none to settle to.
    private func returnedAsFailedType(_ expr: borrowing Expr) -> CheckedExpr? {
        errors.taint()
        if let value = expressions.value(of: copy expr) {
            expressions.reportMistakes(in: value, at: .returned)
        }
        return nil
    }

    /// Checks `statement`, giving a checked statement for each binding of a declaration, those `checkStaticIf` gives
    /// for a `static if`, and one for any other statement. Each is nil where it fails.
    private func check(_ statement: borrowing Stmt) -> [CheckedStmt?] {
        switch statement.kind {
        case .declaration(let kind, let bindings):
            return bindings.map { bindingChecker.check($0, declaredWith: kind) }
        case .expression(let expr):
            return [checkExpressionStatement(expr)]
        case .drop(let value):
            return [checkDropped(value).map { .expression($0) }]
        case .assign(let target, let op, let value):
            return [assignmentChecker.assign(value, op: op, to: target, in: statement.location)]
        case .whileStmt(let condition, let body):
            return [checkWhile(condition, body: body)]
        case .forStmt(let loop):
            return [ForLoopChecker(expressions: expressions).check(loop)]
        case .staticIf(let staticIf):
            return checkStaticIf(staticIf)
        case .breakStmt:
            return [isInsideLoop("break", at: statement.location) ? .breakStmt : nil]
        case .continueStmt:
            return [isInsideLoop("continue", at: statement.location) ? .continueStmt : nil]
        case .returnStmt(let value?):
            return [returned(value).map { .returnStmt($0) }]
        case .returnStmt(nil):
            return [checkEmptyReturn(at: statement.location)]
        // A statement that failed to parse was reported there, and leaves the body tainted. The names it binds are
        // declared as failed, so their uses report nothing more.
        case .error(let boundNames):
            errors.taint()
            for name in boundNames {
                expressions.names.declareFailed(name)
            }
            return [nil]
        }
    }

    /// Checks `expr` as a statement, giving the checked statement, or nil where it fails.
    private func checkExpressionStatement(_ expr: borrowing Expr) -> CheckedStmt? {
        // An `if` runs one of its branches.
        if case .if(let ifExpr) = expr.kind {
            return checkIf(ifExpr, in: expr.location)
        }

        // An `unsafe` block runs its statements where it stands, in a scope of their own.
        if case .unsafeBlock(let unsafeBlock) = expr.kind {
            let body = BodyChecker(expressions: expressions.insideUnsafe(at: expr.location))
            return .scope(body.check(unsafeBlock.block))
        }

        // A `when` runs the statements of the arm it chooses.
        if case .when(let match) = expr.unparenthesized.kind {
            let checker = WhenChecker(expressions: expressions, range: expr.location)
            return checker.statement(match)
        }

        // A `consume` destroys the value it moves out of its place, as `_ =` before it would.
        if case .consume = expr.kind {
            return checkDropped(copy expr).map { .expression($0) }
        }

        // Any other expression gives a value that no code uses.
        return checkUnused(copy expr).map { .expression($0) }
    }

    /// Checks `ifExpr`, the `if` that `range` covers, as a statement, whose branches give no value.
    private func checkIf(_ ifExpr: borrowing IfExpr, in range: consuming SourceLocation) -> CheckedStmt? {
        // Check the condition, and each branch as a block of statements.
        let condition = expressions.check(ifExpr.condition, expecting: Expectation(.bool, at: .operand))
        let then = CheckedBranch(statements: check(ifExpr.then), value: nil)
        let otherwise = CheckedBranch(statements: ifExpr.otherwise.map { check($0) } ?? [], value: nil)

        // A condition that failed was reported.
        guard let condition else {
            return nil
        }

        // Build the `if` as an expression that gives no value.
        let kind = CheckedExprKind.if(condition: condition, then: then, otherwise: otherwise)
        return .expression(CheckedExpr(kind: kind, type: .void, range: range))
    }

    /// Checks the branch of `staticIf` that the target takes, whose statements run where it stands, in a scope of their
    /// own. The other branches aren't checked, so they may name what only another target declares, but what they do
    /// with the locals in scope counts where the `static if` stands. Gives the mark of those uses and the scope of the
    /// branch taken, each only where there is one.
    private func checkStaticIf(_ staticIf: borrowing StaticIf<Block>) -> [CheckedStmt?] {
        // A condition that failed leaves the body without a meaning, since any branch may have been the one to run.
        guard let branches = expressions.module.target.branches(of: staticIf, reporting: errors) else {
            errors.taint()
            return [nil]
        }

        // Find the locals that only another target's branch uses, before the taken branch declares its own.
        let names = namesReadElsewhere(untaken: branches.untaken)
            .union(namesKeptElsewhere(assignedBy: branches.taken, in: staticIf))

        // Count those uses first, then run the branch taken.
        let reads = otherTargetReads(of: names)
        let taken = branches.taken.map { CheckedStmt.scope(check($0)) }
        return [reads, taken].filter { $0 != nil }
    }

    /// The names that `untaken`, the branches the target doesn't take, may read.
    private func namesReadElsewhere(untaken: [Block]) -> Set<String> {
        untaken.reduce(into: []) { names, branch in names.formUnion(BranchUses(of: branch).read) }
    }

    /// The names that `taken`, the branch of `staticIf` the target takes, assigns, and that some other platform's
    /// branch, or the lack of one, doesn't assign whole. On that platform the value from before the `static if` goes
    /// on past it, where later code may read it.
    private func namesKeptElsewhere(assignedBy taken: Block?, in staticIf: StaticIf<Block>) -> Set<String> {
        // Only what the taken branch assigns differs from what another platform keeps.
        guard let taken else {
            return []
        }

        // Find what each other platform assigns whole.
        let overwrittenElsewhere = expressions.module.target.branchesOfOtherPlatforms(in: staticIf).map { branch in
            branch.map { BranchUses(of: $0).overwritten } ?? [:]
        }

        // Keep each name that one of them leaves as it was on some run whose later code may read it.
        let uses = BranchUses(of: taken)
        return uses.assigned.filter { name in
            overwrittenElsewhere.contains { overwritten in
                guard let exits = overwritten[name] else {
                    return true
                }
                return exits.contains { mayBeRead(name, assignedInPart: uses.assignedInPart.contains(name), after: $0) }
            }
        }
    }

    /// Whether code that runs after a run leaves by `exit` may read what the local called `name` holds then, or a part
    /// of it where `isAssignedInPart` says that the target's branch assigns one. A name that no local has holds nothing
    /// to read.
    private func mayBeRead(_ name: String, assignedInPart isAssignedInPart: Bool, after exit: BranchUses.Exit) -> Bool {
        guard let local = expressions.names.local(named: name) else {
            return false
        }

        // A pass leaves the locals declared before its loop to the next pass and to the code after the loop.
        if exit == .pass, let declaredBefore = jumps.localsBeforeLoop, local.index < declaredBefore {
            return true
        }

        // Any other local ends at the exit, but what it only names lives on.
        let ending = expressions.names[local]
        guard ending.kind.ownsValue else {
            return true
        }

        // A `deinit` that runs as the local ends may read a part of it, but is no use of the whole.
        return isAssignedInPart && expressions.module.declarations.types.table.needsDestroying(ending.type)
    }

    /// The statement that marks the locals in scope that `names` name, or nil where they name none. Each is marked
    /// before the taken branch, since another platform's run reaches it in place of that branch.
    private func otherTargetReads(of names: Set<String>) -> CheckedStmt? {
        let locals = names.compactMap { expressions.names.local(named: $0) }.sorted()
        return locals.isEmpty ? nil : .otherTargetReads(locals)
    }

    private func checkWhile(_ condition: Expr, body: Block) -> CheckedStmt? {
        let alwaysHolds = Reachability.alwaysHolds(condition)
        let condition = expressions.check(condition, expecting: Expectation(.bool, at: .operand))
        let body = checkLoopBody(body)
        return condition.map { .whileStmt(condition: $0, alwaysHolds: alwaysHolds, body: body) }
    }

    /// Checks `body` as a loop's body, where a `break` or a `continue` may be.
    private func checkLoopBody(_ body: Block) -> [CheckedStmt] {
        BodyChecker(expressions: expressions.insideLoop).check(body)
    }

    /// Checks a `return` without a value, reporting it in a function that returns a value.
    private func checkEmptyReturn(at range: SourceLocation) -> CheckedStmt? {
        // A Void function, or one whose result type isn't known, may return without a value.
        guard let result = jumps.result.type, result != .void else {
            return .returnStmt(nil)
        }
        errors.report(.missingReturnValue(type: expressions.typeName(of: result)), at: range)
        return nil
    }

    /// Checks `expr` as a statement, whose value no code uses, so it must be Void.
    private func checkUnused(_ expr: Expr) -> CheckedExpr? {
        // An expression that failed was reported. The statement only reads a place it names, so a mistake in it moves
        // nothing out of the place.
        guard let value = expressions.check(expr, at: .statement) else {
            return nil
        }
        guard !TypeFit.fits(value.type, .void) else {
            return value
        }

        // A value that no code uses is a mistake, unless `_ =` drops it on purpose. The statement keeps a meaning all
        // the same: it drops the value it reads.
        errors.reportKeepingMeaning(unusedValueError(for: value), at: value.range)
        return value
    }

    /// The error for `value`, which no code uses, saying what to write to drop it.
    private func unusedValueError(for value: borrowing CheckedExpr) -> ErrorCode {
        // Most values have a form that drops them.
        if let drop = expressions.dropMark(of: value) {
            return .unusedValue(type: expressions.typeName(of: value.type), drop: drop)
        }

        // A part of a temporary that can't be moved out of it drops with the rest of it, unless the temporary only
        // leads to a place that a branch lends.
        let place = expressions.module.diagnosticText(at: value.range)
        if case .place(let part, _) = value.kind, case .temporary(let holder) = part.root, !holder.lendsPlace {
            return .partOfUnusedValue(place: place, holder: expressions.module.diagnosticText(at: holder.range))
        }

        // Any other place keeps its value whatever the statement does.
        return .uselessPlace(place: place)
    }

    /// Checks `expr` as the value of `_ =`, which a temporary holds until the statement drops it. The temporary owns
    /// its value, as any assignment's target does, so its position reports a place it can't take.
    private func checkDropped(_ expr: Expr) -> CheckedExpr? {
        // An expression that failed was reported.
        guard let value = expressions.check(expr, at: .drop) else {
            return nil
        }

        // A temporary lies on the stack, so one too large for it is reported.
        return declarations.fittingOnStack(value, reporting: errors)
    }

    /// Whether a loop encloses the `keyword` statement, reporting it when none does.
    private func isInsideLoop(_ keyword: String, at range: SourceLocation) -> Bool {
        // Inside a loop, `break` and `continue` have a loop to leave or go on with.
        if jumps.localsBeforeLoop != nil {
            return true
        }
        errors.report(.outsideLoop(keyword: keyword), at: range)
        return false
    }
}
