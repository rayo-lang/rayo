import RayoCheckedModule
import RayoDiagnostics
import RayoSource
import RayoSyntax

/// The rules for a place that changes, whether an assignment changes it or `mutable` lends it for change, so the two
/// decide alike which places can change. A temporary never changes, since it ends with its statement. Each conformer
/// says how it changes its place, and what it reports for a `let`, a `ref let` or a temporary that may not change so.
protocol ChangeablePlaceRules: PlaceRules {
    var expressions: ExpressionChecker { get }

    /// How these rules' place changes, which decides the locals it may start from.
    var change: PlaceChange { get }

    /// The error for a place that starts from the `let` called `name` and may not change so.
    func refusal(toChangeLet name: String) -> ErrorCode

    /// The error for a place that starts from the `ref let` called `name`, whole or part by part, and may not change
    /// so.
    func refusal(toChangeReferenceLet name: String, holdsParts: Bool) -> ErrorCode

    /// The error for a place that starts from `temporary`, which ends with its statement.
    func refusal(toChange temporary: CheckedExpr) -> ErrorCode
}

extension ChangeablePlaceRules {
    /// Checks a root that is no name, such as a call or a literal, as a temporary, which never changes. A place that
    /// goes on from it has the root refused last, after the rest of the place.
    func root(_ expr: Expr, holdsParts: Bool) -> TypedPlace? {
        // A value that failed was reported, and so is one too large for the stack.
        guard let value = expressions.check(expr, at: .operand), let temporary = expressions.temporary(holding: value)
        else {
            return nil
        }
        guard holdsParts else { return refuse(refusal(toChange: value), at: expr.location) }
        return temporary
    }

    /// Checks the place that `target` names under these rules, checking its root last.
    func changedPlace(_ target: Expr) -> TypedPlace? {
        // A place that failed was reported.
        guard let changed = expressions.place(target, under: self) else { return nil }

        // A place that is its root whole had the root checked as the rules found it. A `let` field or a value
        // property inside the root never changes, whatever holds it, so it was reported ahead of the root.
        guard !changed.place.steps.isEmpty else { return changed }
        if let refusal = refusal(toChange: changed.place.root, holdsParts: true) {
            return refuse(refusal, at: changed.place.root.range)
        }
        return changed
    }

    /// Whether the place may start from `local`. One that changes only part of it has it checked last.
    func admits(_ local: LocalID, at range: SourceLocation, holdsParts: Bool) -> Bool {
        guard !holdsParts, let refusal = refusal(toChange: local, holdsParts: false) else { return true }
        expressions.module.errors.report(refusal, at: range)
        return false
    }

    /// Admits a `var` field alone, since a `let` field never changes, whatever holds it.
    func admits(_ field: Field, at nameRange: SourceLocation) -> Bool {
        guard field.kind == .var else {
            expressions.module.errors.report(.changeOfLetField(field: field.name), at: nameRange)
            return false
        }
        return true
    }

    /// Refuses a value property, such as an array's count, whose value no place holds, so nothing in it changes.
    func place(holding property: CheckedExpr, at nameRange: SourceLocation) -> TypedPlace? {
        refuse(.changeOfCount, at: nameRange)
    }

    /// The error for a change of `temporary`, which ends with its statement, so the change would do nothing.
    func refusal(toChange temporary: CheckedExpr) -> ErrorCode {
        .assignToTemporary(temporary: expressions.module.diagnosticText(at: temporary.range))
    }

    /// Reports why the place can't change, and returns nil in place of the place.
    func refuse(_ error: ErrorCode, at range: SourceLocation) -> TypedPlace? {
        expressions.module.errors.report(error, at: range)
        return nil
    }

    /// The error for a place that changes `root`, whole or part by part, or nil where it may.
    func refusal(toChange root: CheckedPlaceRoot, holdsParts: Bool) -> ErrorCode? {
        switch root {
        case .local(let local, _): refusal(toChange: local, holdsParts: holdsParts)
        case .temporary(let value): refusal(toChange: value)
        // The place at a pointer's address may change, whatever holds the pointer.
        case .pointee: nil
        }
    }

    /// The error for a place that starts from `local`, whole or part by part, or nil where it may change so.
    private func refusal(toChange local: LocalID, holdsParts: Bool) -> ErrorCode? {
        let declared = expressions.names[local]
        return switch ChangedPlace(local: declared.kind, isPart: holdsParts).refusal(of: change) {
        case nil: nil
        // A plain method's `self` changes only in a `mutating` one.
        case .borrowedParameter? where local == expressions.names.selfParameter: .changeOfSelfInPlainMethod
        case .borrowedParameter?:
            .changeOfBorrowedParameter(name: declared.name, type: expressions.typeName(of: declared.type))
        case .let?: refusal(toChangeLet: declared.name)
        case .ownedPayload?: .reassignedPayload(name: declared.name)
        case .refLet?: refusal(toChangeReferenceLet: declared.name, holdsParts: holdsParts)
        }
    }
}
