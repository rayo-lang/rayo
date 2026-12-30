import RayoCheckedModule
import RayoDiagnostics
import RayoSource
import RayoSyntax

/// Checks a function body's statements, block by block, and the loops and returns among them.
struct BodyChecker {
    private let expressions: ExpressionChecker

    /// A checker of `body`, of the function that `signature` declares, with the function's parameters and its `self` as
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
            jumps: JumpTargets(result: signature.returned),
            unsafeOperations: UnsafeOperations(),
            enclosingUnsafe: nil,
        )
        self.init(expressions: expressions)

        // Declare the function's `self` where it is a parameter, then the parameters that the source writes, in the
        // scope around the body's blocks. An initializer's `self` is no parameter, and comes after them.
        let isParameter = signature.namespace.receiver != nil
        if isParameter {
            declareSelf(of: signature.namespace, at: body.nameRange)
        }
        bindingChecker.declare(body.parameters, declaredAs: signature.parameters)
        if !isParameter {
            declareSelf(of: signature.namespace, at: body.nameRange)
        }
    }

    /// Declares the `self` that a function of `namespace` has, where it has one, which the source names at `range`.
    private func declareSelf(of namespace: borrowing FunctionNamespace, at range: consuming SourceLocation) {
        if let owner = namespace.owningStruct, let kind = namespace.selfKind {
            expressions.names.declareSelf(of: owner, as: kind, at: range)
        }
    }

    /// Checks `block`, the function's whole body, with what its `self` needs around the statements that the source
    /// writes.
    func checkBody(_ block: borrowing Block) -> [CheckedStmt] {
        opening + check(copy block) + closing(copy block)
    }

    /// The statement that the body begins with for its `self`, or none where it needs none.
    var opening: [CheckedStmt] {
        // Most functions have no `self`, or one that they only borrow.
        let names = expressions.names
        guard let selfLocal = names.selfLocal else {
            return []
        }
        let local = names[selfLocal]

        // An initializer's `self` holds no value yet.
        if selfMaker != nil {
            return [.binding(selfLocal, at: local.range, nil)]
        }

        // The declaration of a `consuming` method or a `deinit` says that the body ends the value, so one that never
        // reads `self` still uses it.
        guard local.kind.parameterConvention == .owned else {
            return []
        }
        let place = CheckedPlace(root: .local(selfLocal, range: local.range))
        return [.expression(CheckedExpr(kind: .place(place, .lend), type: local.type, range: local.range))]
    }

    /// The return of the value that an initializer makes, where a run reaches the end of `block`, its body. Any other
    /// body has none.
    private func closing(_ block: borrowing Block) -> [CheckedStmt] {
        guard let made = madeSelf(returnedAt: block.closingBrace), reachability.canComplete(block) else {
            return []
        }
        return [.returnStmt(made)]
    }

    /// The value that an initializer makes, which its `self` gives up where the body returns at `range`, or nil in any
    /// other body.
    private func madeSelf(returnedAt range: borrowing SourceLocation) -> CheckedExpr? {
        guard selfMaker != nil, let (place, type) = expressions.names.selfPlace(at: range) else {
            return nil
        }
        return CheckedExpr(kind: .place(place, .move), type: type, range: copy range)
    }

    /// What makes the body's `self`, where the body is an initializer's, or nil in any other.
    private var selfMaker: SelfMaker? {
        let names = expressions.names
        guard let selfLocal = names.selfLocal, case .initSelf(let maker) = names[selfLocal].kind else {
            return nil
        }
        return maker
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

    /// Checks `statement`, giving a checked statement for each binding of a declaration, one or none for a `static if`,
    /// one or two for a `return`, and one for any other statement. Each is nil where it fails.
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
            return checkReturn(of: value, at: statement.location)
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

        // In a struct's initializer, `self.init(…)` makes the value.
        if case .call(let callee, let arguments) = expr.kind, callee.namesInitializerOfSelf, selfMaker == .delegation {
            return checkMakingSelf(by: callee, passing: arguments, in: expr.location)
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

    /// Checks `self.init(arguments)`, the statement at `range`, whose callee is `callee`: a call of another of the
    /// struct's initializers, whose value `self` takes.
    private func checkMakingSelf(
        by callee: borrowing Expr,
        passing arguments: borrowing [Argument],
        in range: borrowing SourceLocation,
    ) -> CheckedStmt? {
        // The struct's initializers are the call's candidates.
        guard let (place, type) = expressions.names.selfPlace(at: callee.location) else {
            preconditionFailure("an initializer has a 'self'")
        }
        let made = CallChecker(expressions: expressions).typeCall(
            of: type,
            named: "self.init",
            at: callee.location,
            passing: arguments,
            in: range,
        )
        return made.map { .makeSelf(place, $0) }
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
    /// own. The other branches are no part of the program, so they may name what only another target declares. Gives no
    /// statement where the target takes no branch.
    private func checkStaticIf(_ staticIf: borrowing StaticIf<Block>) -> [CheckedStmt?] {
        do {
            return try expressions.module.target.takenBranch(of: staticIf).map { [.scope(check($0))] } ?? []
        } catch {
            // A condition that failed leaves the body without a meaning, since any branch may have been the one to run.
            error.report(to: errors)
            errors.taint()
            return [nil]
        }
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

    /// Checks `return value`, written at `range`, as the statements that it runs. One in an initializer computes its
    /// value, which must be Void, and then returns the value that the body made.
    private func checkReturn(of value: borrowing Expr, at range: borrowing SourceLocation) -> [CheckedStmt?] {
        // A value that failed was reported.
        guard let returned = returned(copy value) else {
            return [nil]
        }
        if let made = madeSelf(returnedAt: range) {
            return [.expression(returned), .returnStmt(made)]
        }
        return [.returnStmt(returned)]
    }

    /// Checks a `return` without a value, reporting it in a function that returns a value. One in an initializer
    /// returns the value that the body made.
    private func checkEmptyReturn(at range: SourceLocation) -> CheckedStmt? {
        // A Void function, or one whose result type isn't known, may return without a value.
        guard let result = jumps.result.type, result != .void else {
            return .returnStmt(madeSelf(returnedAt: range))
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
        if jumps.loops > 0 {
            return true
        }
        errors.report(.outsideLoop(keyword: keyword), at: range)
        return false
    }
}
