import RayoCheckedModule
import RayoDiagnostics
import RayoSource
import RayoSyntax

/// Checks the bodies of the functions that a module declares, each once, when something first asks what it gives: a
/// call whose result type it gives, or the check of every function.
struct FunctionChecker {
    /// The module that declares the functions, as their bodies see it.
    let module: DeclaredModule
    /// What the module's checks report, which each body adds its errors to.
    private let errors: ErrorList
    /// What is known of each body so far.
    private let bodies = FunctionBodies()

    /// A checker of the bodies of `module`, reporting into `errors`.
    init(of module: consuming DeclaredModule, reporting errors: consuming ErrorList) {
        self.module = module
        self.errors = errors
    }

    /// Checks every function of the module, and gives each in the order of its ID: its declaration, nil where it
    /// failed, and its body, nil where it has none or it is tainted.
    func checkedFunctions() -> [(declaration: FunctionDeclaration?, body: CheckedBody?)] {
        // Check each function on its own.
        let functions: [(declaration: FunctionDeclaration?, body: CheckedBody?)] = module.functionIDs.map { id in
            // Check every body, also that of a function whose declaration failed, for the errors in it.
            let check = body(of: id)

            // No later stage could use the body of a function whose declaration failed.
            let declaration = declaration(of: id)
            return (declaration, declaration == nil ? nil : check.body)
        }

        // Then follow the calls between initializers.
        reportEndlessInitializers(among: functions.map(\.body))
        return functions
    }

    /// Reports the initializers that only ever call each other by `self.init`, among the module's functions, whose
    /// bodies are `bodies` in the order of their IDs.
    private func reportEndlessInitializers(among bodies: borrowing [CheckedBody?]) {
        // Find the initializers that call another by `self.init`, as a struct's do.
        let delegating = zip(module.functionIDs, copy bodies).compactMap { id, body in
            guard let body, case .initializers(_, makingSelfBy: .delegation) = module[id].signature.namespace else {
                return nil as (id: FunctionID, body: CheckedBody)?
            }
            return (id: id, body: body)
        }

        // Report the first of each group that never ends.
        for id in DelegationChecker(of: delegating).endless {
            guard let body = module[id].kind.writtenBody else {
                preconditionFailure("only an initializer that the source writes calls 'self.init'")
            }
            errors.report(.endlessDelegation(signature: "\(module[id].signature)"), at: body.nameRange)
        }
    }

    /// What the module gives another that sees it, whose calls can't ask this checker for a result type that a body
    /// gives.
    func exportedDeclarations() -> ExportedDeclarations {
        // Give the functions whose result types are known, and the names of the rest.
        var failed = module.declarations.failedFunctions
        var functions: [Signature] = []
        for id in module.calledByName {
            let signature = module[id].signature
            if let known = resolved(signature) {
                functions.append(known)
            } else {
                failed.insert(signature.name)
            }
        }

        // Give the members of its types alike, and the ID its last function leaves off at.
        return ExportedDeclarations(
            functions: functions,
            failedFunctions: failed,
            members: module.declarations.members.mapValues { $0.resolved(by: resolved) },
            primaryInitializers: module.declarations.primaryInitializers,
            cFunctions: module.cFunctions,
            nextFunctionIndex: module.nextFunctionIndex,
        )
    }

    /// `signature`, of a function the module declares, with its result type known, or nil where the function's
    /// declaration failed.
    private func resolved(_ signature: consuming Signature) -> Signature? {
        // A function that failed has no result type a call could use.
        guard case .callee(.function(let id)) = signature.target, !module.hasFailed(id),
              let result = body(of: id).result else {
            return nil
        }

        // Give the type its body gives where none is written.
        var resolved = signature
        resolved.result = .type(result)
        return resolved
    }

    /// The result type of a call to a function, or nil when it isn't known. A result type that depends on itself is
    /// reported at the call, to `errors`, those of the body it lies in.
    func result(
        of signature: borrowing Signature,
        calledAt range: borrowing SourceLocation,
        reporting errors: borrowing BodyErrors,
    ) -> RayoType? {
        switch signature.result {
        // A declared result type is the call's.
        case .type(let type):
            return type

        // A written result type that failed, naming no type, one `main` can't return or one too large for the
        // stack, was reported where it is written.
        case .failed, .tooLargeForStack:
            return nil

        // A body that gives the result type is checked for it, if it hasn't been yet. Its code nests in the call's, so
        // the two count toward one limit.
        case .givenByBody(let id):
            switch bodies.checkForCall(of: id, nesting: levels(ofBody: id), by: { checkBody(of: id) }) {
            // A body that gives none failed the function's declaration, which taints the body that calls it.
            case .checked(let body):
                if body.result == nil {
                    errors.taint()
                }
                return body.result
            case .beingChecked:
                errors.report(.resultDependsOnItself(signature: "\(signature)"), at: copy range)
                return nil
            case .tooDeep:
                let limit = NestingKind.expression.maximumDepth
                errors.report(.resultTooDeep(signature: "\(signature)", limit: limit), at: copy range)
                return nil
            }
        }
    }

    /// The declaration of the function `id`, whose body is checked already; nil when its signature failed, its body
    /// gives no result type, which fails it, or it is a C function named `_` or of a symbol another declares.
    private func declaration(of id: borrowing FunctionID) -> FunctionDeclaration? {
        // A function that failed has no declaration.
        guard !module.hasFailed(id) else {
            return nil
        }
        guard let result = body(of: id).result else {
            return nil
        }

        // Give each parameter the type it resolves to, so a C alias written there becomes the type it stands for.
        let function = module[copy id]
        let signature = function.signature
        let parameters = signature.namespace.receiverParameter + signature.parameters.compactMap(\.declared)

        // Declare it by its own name, its owner and its parameters, which give its shown name.
        return FunctionDeclaration(
            ownName: signature.ownName,
            module: module.name,
            parameters: parameters,
            result: result,
            kind: function.kind.functionKind,
            owner: signature.namespace.declaredOwner,
        )
    }

    /// The body of the function `id`, checked when this first asks for it.
    private func body(of id: borrowing FunctionID) -> BodyCheck {
        // The record marks it as being checked while it is, so a call back into it finds the cycle.
        let id = copy id
        return bodies.check(of: id, nesting: levels(ofBody: id)) { checkBody(of: id) }
    }

    /// How many levels deep the code of the function `id`'s body nests, the body itself included, or none where it
    /// writes no body.
    private func levels(ofBody id: borrowing FunctionID) -> Int {
        module[copy id].kind.writtenBody.map { $0.block.levels + 1 } ?? 0
    }

    /// Checks the body of the function `id`. One that writes none has only the result it declares.
    private func checkBody(of id: borrowing FunctionID) -> BodyCheck {
        let function = module[copy id]
        guard let written = function.kind.writtenBody else {
            return BodyCheck(result: function.signature.result.type, body: nil)
        }
        return checkBody(written, as: function.signature)
    }

    /// Checks `written`, with its parameters as its first locals, as the body of the function that `signature`
    /// declares.
    private func checkBody(_ written: borrowing WrittenBody, as signature: borrowing Signature) -> BodyCheck {
        // Give the body a checker and errors of its own.
        let errors = BodyErrors(reportingTo: errors)
        let body = BodyChecker(
            functions: self,
            body: copy written,
            declaredAs: copy signature,
            reporting: errors,
        )

        // Check an implicit return against the function's result type.
        let block = written.block
        if signature.returned.type != .void, let value = block.implicitReturn(following: body.reachability) {
            let returned = body.returned(value).flatMap {
                fittingWhereGivenByBody($0, of: signature, reporting: errors)
            }
            let statements = body.opening + body.statements(returning: returned)
            return BodyCheck(
                result: bodyResult(of: signature, returning: returned),
                body: finished(body, of: statements, reporting: errors),
            )
        }

        // Any other body is checked statement by statement, and a missing `return` on a path to its end is reported.
        let statements = body.checkBody(block)
        reportMissingReturn(from: block, as: signature, following: body.reachability, reporting: errors)
        return BodyCheck(
            result: signature.result.type,
            body: finished(body, of: statements, reporting: errors),
        )
    }

    /// The body of `statements`, which `checker` checked, or nil where it is tainted. Reports the places that its
    /// blocks lend past their ends.
    private func finished(
        _ checker: borrowing BodyChecker,
        of statements: consuming [CheckedStmt],
        reporting errors: borrowing BodyErrors,
    ) -> CheckedBody? {
        // A body with an error may lack the statement that a place's block or its use would come from.
        guard !errors.isTainted else {
            return nil
        }

        // A place that ends too soon taints the body too.
        let body = CheckedBody(locals: checker.locals, statements: statements)
        EndedPlaceChecker.check(body, in: module, reporting: copy errors)
        return errors.isTainted ? nil : body
    }

    /// `returned`, the single expression the body of the function that `signature` declares returns, or nil where
    /// it gives the function's result type and is too large for the stack, which is reported.
    private func fittingWhereGivenByBody(
        _ returned: consuming CheckedExpr,
        of signature: borrowing Signature,
        reporting errors: borrowing BodyErrors,
    ) -> CheckedExpr? {
        // A written result type was checked where it is written.
        guard case .givenByBody = signature.result else {
            return returned
        }
        return module.declarations.fittingOnStack(returned, reporting: errors)
    }

    /// The result type of the function that `signature` declares, whose body is a single expression that checks to
    /// `returned`: the declared type, or the expression's when no type is written.
    private func bodyResult(
        of signature: borrowing Signature,
        returning returned: borrowing CheckedExpr?,
    ) -> RayoType? {
        // A declared result type is the function's, whatever the expression's type.
        guard case .givenByBody = signature.result else {
            return signature.result.type
        }
        return (copy returned)?.type
    }

    /// Reports a missing return when a function that promises a value can reach its closing brace.
    private func reportMissingReturn(
        from block: borrowing Block,
        as signature: borrowing Signature,
        following reachability: borrowing Reachability,
        reporting errors: borrowing BodyErrors,
    ) {
        // A function that returns Void, or whose result type failed and was reported, needs no `return`; nor does an
        // initializer, or a body that can't run to its end.
        guard let result = signature.returned.type, result != .void,
              reachability.canComplete(block) else {
            return
        }
        errors.report(.missingReturn(signature: "\(signature)"), at: block.closingBrace)
    }
}
