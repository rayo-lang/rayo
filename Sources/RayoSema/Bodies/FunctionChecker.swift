import RayoCheckedModule
import RayoDiagnostics
import RayoSource
import RayoSyntax

/// Checks the bodies of the functions that a module declares, each once, when something first asks what it gives: a
/// call whose result type it gives, or the check of every function.
final class FunctionChecker {
    /// The module that declares the functions, as their bodies see it.
    let module: DeclaredModule
    /// What the module's checks report, and what is known of each body so far.
    let errors: ErrorList

    /// A checker of the bodies of `module`, which see the declarations of `prelude` too, reporting into `errors`.
    init(
        of module: borrowing DeclaredModule,
        beside prelude: borrowing ExportedDeclarations,
        reporting errors: consuming ErrorList,
    ) {
        self.module = module.seeing(prelude, reporting: errors)
        self.errors = errors
    }

    /// Checks every function of the module, and gives each in the order of its ID: its declaration, nil where it
    /// failed, and its body, nil where it has none or it is tainted.
    func checkedFunctions() -> [(declaration: FunctionDeclaration?, body: CheckedBody?)] {
        // Check every body, also that of a function whose declaration failed, for the errors in it.
        let ids = module.functionIDs
        for id in ids {
            _ = body(of: id)
        }

        // A function whose declaration failed has no body a later stage could use, and nor has a tainted one.
        return ids.map { id in
            let declaration = declaration(of: id)
            let isUsable = declaration != nil && !errors.bodies.isTainted(id)
            return (declaration, isUsable ? body(of: id).body : nil)
        }
    }

    /// What the module gives another that sees it, whose calls can't ask this checker for a result type that a body
    /// gives.
    func exportedDeclarations() -> ExportedDeclarations {
        ExportedDeclarations(
            functions: module.calledByName.compactMap { resolved(module[$0].signature) },
            members: module.declarations.members.mapValues { $0.resolved(by: resolved) },
            primaryInitializers: module.declarations.primaryInitializers,
            cFunctions: module.cFunctions,
        )
    }

    /// `signature`, of a function the module declares, with its result type known, or nil where the function's
    /// declaration failed.
    private func resolved(_ signature: consuming Signature) -> Signature? {
        // A function that failed has no result type a call could use.
        guard !signature.hasFailed, case .callee(.function(let id)) = signature.target,
              let result = body(of: id).result else {
            return nil
        }

        // Give the type its body gives where none is written.
        var resolved = signature
        resolved.result = .type(result)
        return resolved
    }

    /// The result type of a call to a function, or nil when it isn't known. A result type that depends on itself is
    /// reported at the call.
    func result(
        of signature: borrowing Signature,
        calledAt range: borrowing SourceLocation,
    ) -> RayoType? {
        switch signature.result {
        // A declared result type is the call's.
        case .type(let type):
            return type

        // A written result type that failed, naming no type, one `main` can't return or one too large for the
        // stack, was reported where it is written.
        case .failed, .tooLargeForStack:
            return nil

        // A body being checked can't give its result type to a call inside it, directly or through other calls.
        case .givenByBody(let id) where errors.bodies.isBeingChecked(id):
            errors.report(.resultDependsOnItself(signature: "\(signature)"), at: copy range)
            return nil

        // Any other body that gives the result type is checked for it, if it hasn't been yet. Its code nests in the
        // call's, so the two count toward one limit.
        case .givenByBody(let id):
            guard errors.bodies.fits(id, nesting: levels(ofBody: id)) else {
                let limit = NestingKind.expression.maximumDepth
                errors.report(.resultTooDeep(signature: "\(signature)", limit: limit), at: copy range)
                return nil
            }
            let result = body(of: id).result
            errors.bodies.nest(id)

            // A body that gives none failed the function's declaration, which taints the body that calls it.
            if result == nil {
                errors.bodies.taint()
            }
            return result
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
        return errors.bodies.check(of: id, nesting: levels(ofBody: id)) { checkBody(of: id) }
    }

    /// How many levels deep the code of the function `id`'s body nests, the body itself included, or none where it
    /// writes no body.
    private func levels(ofBody id: borrowing FunctionID) -> Int {
        guard case .function(let declaration) = module[copy id].kind,
              case .body(let block) = declaration.implementation else {
            return 0
        }
        return block.levels + 1
    }

    /// Checks the body of the function `id`.
    private func checkBody(of id: borrowing FunctionID) -> BodyCheck {
        let function = module[copy id]
        return switch function.kind {
        case .function(let declaration):
            switch declaration.implementation {
            case .body(let block):
                checkBody(block, of: declaration, as: function.signature)
            case .external:
                BodyCheck(result: function.signature.result.type, body: nil)
            }
        case .primaryInitializer(let id),
            .enumCase(let id, _):
            BodyCheck(result: .named(.structure(id)), body: nil)
        }
    }

    /// Checks the body that `function` writes, with its parameters as its first locals, as the body of the function
    /// that `signature` declares.
    private func checkBody(
        _ block: borrowing Block,
        of function: borrowing FuncDecl,
        as signature: borrowing Signature,
    ) -> BodyCheck {
        // Give the body a checker of its own.
        let body = BodyChecker(functions: self, function: copy function, declaredAs: copy signature)

        // Check an implicit return against the function's result type.
        if signature.result.type != .void, let value = block.implicitReturn(following: body.reachability) {
            let returned = body.returned(value).flatMap { fittingWhereGivenByBody($0, of: signature) }
            let statements = body.receiverUse + body.statements(returning: returned)
            return BodyCheck(
                result: bodyResult(of: signature, returning: returned),
                body: finished(body, of: statements)
            )
        }

        // Any other body is checked statement by statement, and a missing `return` on a path to its end is reported.
        let statements = body.receiverUse + body.check(block)
        reportMissingReturn(from: block, as: signature, following: body.reachability)
        return BodyCheck(
            result: signature.result.type,
            body: finished(body, of: statements)
        )
    }

    /// The body of `statements`, which `checker` checked. Reports the places that its blocks lend past their ends.
    private func finished(_ checker: borrowing BodyChecker, of statements: consuming [CheckedStmt]) -> CheckedBody {
        // A body with an error may lack the statement that a place's block or its use would come from.
        let body = CheckedBody(locals: checker.locals, statements: statements)
        if !errors.bodies.isCheckingTaintedBody {
            EndedPlaceChecker.check(body, in: module, reporting: errors)
        }
        return body
    }

    /// `returned`, the single expression the body of the function that `signature` declares returns, or nil where
    /// it gives the function's result type and is too large for the stack, which is reported.
    private func fittingWhereGivenByBody(
        _ returned: consuming CheckedExpr,
        of signature: borrowing Signature,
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
    ) {
        // A function that returns Void, or whose result type failed and was reported, needs no `return`; nor does a
        // body that can't run to its end.
        guard let result = signature.result.type, result != .void,
              reachability.canComplete(block) else {
            return
        }
        errors.report(.missingReturn(signature: "\(signature)"), at: block.closingBrace)
    }
}
