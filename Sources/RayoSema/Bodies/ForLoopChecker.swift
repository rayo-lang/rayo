import RayoCheckedModule
import RayoDiagnostics
import RayoSyntax

/// Checks a `for` loop: what it goes over, the name each value has, and what runs for each.
struct ForLoopChecker {
    let expressions: ExpressionChecker
    private var names: NameScopes { expressions.names }
    private var errors: ErrorList { expressions.module.errors }

    /// Checks `loop`, whose name only its condition and its body see. Returns nil where a part of it failed.
    func check(_ loop: borrowing ForLoop) -> CheckedStmt? {
        // Check the subject where the name isn't declared yet.
        let subject = subject(of: loop.subject)

        // Declare the name around the condition and the body.
        names.enterBlock()
        defer {
            names.leaveBlock()
        }
        let name = declare(loop.name, holding: subject.map { .scalar($0.type) })

        // Check what runs inside the loop, whatever failed before it.
        let inside = expressions.insideLoop
        let condition = loop.condition.map { inside.check($0, expecting: Expectation(.bool, at: .operand)) }
        let body = BodyChecker(expressions: inside).check(loop.body)

        // A part that failed was reported.
        guard let subject, name.isValid, condition.map({ $0 != nil }) ?? true else {
            return nil
        }
        return .forStmt(CheckedForLoop(subject: subject, name: name.declared, condition: condition ?? nil, body: body))
    }

    /// The range that `expression` gives the loop to go over, or nil after reporting a subject of any other kind.
    private func subject(of expression: borrowing Expr) -> CheckedRange? {
        // A range is checked here, since no value holds one.
        if case .range(let op, let lower, let upper) = expression.unparenthesized.kind {
            return expressions.range(op, from: lower, to: upper, in: expression.location)
        }

        // Any other subject is reported by its type. One that has none reports why as it settles.
        guard let value = expressions.value(of: expression) else {
            return nil
        }
        guard let type = value.typeOrDefault else {
            _ = expressions.settled(value, toward: nil, at: .operand)
            return nil
        }
        errors.report(.notIterable(type: expressions.typeName(of: type)), at: expression.location)
        return nil
    }

    /// Declares `identifier` as the loop's name, which owns a value of `type`, and says whether that worked. `_`
    /// declares nothing. A name whose type isn't known is declared as failed, so its uses report nothing more.
    private func declare(
        _ identifier: borrowing Identifier,
        holding type: consuming RayoType?,
    ) -> (declared: LoopName?, isValid: Bool) {
        // `_` leaves each value unnamed.
        if identifier.text == "_" {
            return (nil, true)
        }

        // Any other name is a local.
        let range = identifier.location
        guard let local = names.declare(identifier.text, type: type, kind: .ownedPart, at: range) else {
            return (nil, false)
        }
        return (LoopName(local: local, range: range), true)
    }
}
