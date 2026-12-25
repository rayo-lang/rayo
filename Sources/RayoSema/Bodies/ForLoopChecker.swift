import RayoCheckedModule
import RayoDiagnostics
import RayoSyntax

/// Checks a `for` loop: what it goes over, the name each value has, and what runs for each.
struct ForLoopChecker {
    let expressions: ExpressionChecker
    private var names: NameScopes { expressions.names }
    private var errors: ErrorList { expressions.module.errors }

    private var holder: SubjectHolder { SubjectHolder(expressions: expressions, position: Position.loopSubject) }

    /// What a loop goes over, before its name is declared.
    private enum Subject {
        case range(CheckedRange)
        case array(HeldSubject, count: Int, element: RayoType)
    }

    /// Checks `loop`, whose name only its condition and its body see. Returns nil where a part of it failed.
    func check(_ loop: borrowing ForLoop) -> CheckedStmt? {
        // Check the subject where the name isn't declared yet.
        let subject = subject(of: loop.subject)

        // Declare the name around the condition and the body.
        names.enterBlock()
        defer {
            names.leaveBlock()
        }
        let name = declare(loop.name, for: subject)

        // Check what runs inside the loop, whatever failed before it.
        let inside = expressions.insideLoop
        let condition = loop.condition.map { inside.check($0, expecting: Expectation(.bool, at: .operand)) }
        let body = BodyChecker(expressions: inside).check(loop.body)

        // A part that failed was reported.
        guard let subject, name.isValid, condition.map({ $0 != nil }) ?? true else {
            return nil
        }
        let checked = checked(subject)
        return .forStmt(CheckedForLoop(subject: checked, name: name.declared, condition: condition ?? nil, body: body))
    }

    /// What `expression` gives the loop to go over, or nil after reporting a subject that no loop goes over.
    private func subject(of expression: borrowing Expr) -> Subject? {
        // A range is checked here, since no value holds one.
        if case .range(let op, let lower, let upper) = expression.unparenthesized.kind {
            return expressions.range(op, from: lower, to: upper, in: expression.location).map { .range($0) }
        }

        // Any other subject is checked on its own, since how it is written says how the loop takes it. One that has no
        // type then reports why as it settles.
        guard let value = expressions.value(of: expression) else {
            return nil
        }
        guard let type = value.typeOrDefault else {
            _ = expressions.settled(value, toward: nil, at: .loopSubject(.none))
            return nil
        }

        // Hold an array until the loop ends, and report a value of any other type.
        guard case .array(let count, let element) = type else {
            errors.report(.notIterable(type: expressions.typeName(of: type)), at: expression.location)
            return nil
        }
        return holder.subject(giving: value).map { .array($0, count: count, element: element) }
    }

    /// Declares `identifier` as the name of each value of `subject`, and says whether that worked. `_` declares
    /// nothing. Where `subject` is nil, the name is declared as failed, so its uses report nothing more.
    private func declare(
        _ identifier: borrowing Identifier,
        for subject: borrowing Subject?,
    ) -> (declared: LoopName?, isValid: Bool) {
        // `_` leaves each value unnamed.
        if identifier.text == "_" {
            return (nil, true)
        }

        // Any other name is a local, which owns an integer of a range, and has an element as the array is held.
        let (name, range) = (identifier.text, identifier.location)
        let local: LocalID? = switch copy subject {
        case nil:
            names.declare(name, type: nil, kind: .ownedPart, at: range)
        case .range(let integers)?:
            names.declare(name, type: .scalar(integers.type), kind: .ownedPart, at: range)
        case .array(let array, _, let element)?:
            holder.declare(name, forPartOf: array, holding: element, at: range)
        }
        guard let local else {
            return (nil, false)
        }
        return (LoopName(local: local, use: use(by: names[local].kind), range: range), true)
    }

    /// How a name of `kind` takes each value from where it lies.
    private func use(by kind: borrowing LocalKind) -> PlaceUse {
        switch copy kind {
        case .refLet:
            .borrow
        case .refVar:
            .lendForChange
        case .let,
            .var,
            .ownedPart,
            .parameter:
            .copy
        }
    }

    /// `subject` as the checked loop holds it.
    private func checked(_ subject: borrowing Subject) -> LoopSubject {
        switch copy subject {
        case .range(let range):
            .range(range)
        case .array(let array, let count, let element):
            .array(HeldArray(local: array.local, value: array.value, count: count, element: element))
        }
    }
}
