import RayoCheckedProgram
import RayoDiagnostics
import RayoSource
import RayoSyntax

/// Checks a match in source order, then joins the selected blocks using the same rules as conditional branches.
struct WhenChecker: ~Copyable {
    let expressions: ExpressionChecker
    let range: SourceRange
    private var names: NameScopes { expressions.names }
    private var declarations: Declarations { expressions.file.declarations }
    private var errors: ErrorList { expressions.file.errors }

    /// The place inspected by the tests and how a selected arm takes its parts.
    private struct Subject {
        var place: CheckedPlace
        var type: RayoType
        var prefix: [CheckedStmt]
        var kind: LocalKind
        var move: CheckedExpr?
    }

    /// A name introduced by a payload pattern.
    private struct Binding {
        let name: String
        let range: SourceRange
        let place: CheckedPlace
        let type: RayoType
    }

    /// The test that must succeed before the bindings can be used.
    private struct Pattern {
        var test: CheckedExpr
        var bindings: [Binding] = []
        let name: String
        let index: Int
        let count: Int
        var parts: [PatternCoverage] = []

        var signature: [String: RayoType] {
            var types: [String: RayoType] = [:]
            for binding in bindings { types[binding.name] = binding.type }
            return types
        }
    }

    func statement(_ match: borrowing WhenExpr) -> [CheckedStmt]? {
        guard let arms = check(match, asStatement: true) else { return nil }
        // The only arm of an exhaustive match always runs, so its moves and assignments are definite.
        if arms.branches.count == 1 { return arms.prefix + arms.branches[0].1.statements }

        guard let value = joined(arms.branches, prefix: arms.prefix),
              let result = expressions.settled(consume value, expecting: Expectation(.void, at: .statement))
        else { return nil }
        return [.expression(consume result)]
    }

    func value(of match: borrowing WhenExpr) -> CheckedValue? {
        guard let arms = check(match, asStatement: false) else { return nil }
        return joined(arms.branches, prefix: arms.prefix)
    }

    private func check(_ match: borrowing WhenExpr, asStatement: borrowing Bool) -> Arms? {
        names.enterBlock()
        defer { names.leaveBlock() }
        guard let subject = subject(of: match.subject) else { return nil }
        guard case .named(.structure(let id)) = subject.type, let cases = declarations.types.cases(of: id) else {
            errors.report(.requiresEnum, at: match.subject.range)
            return nil
        }

        var result = Arms()
        for arm in match.arms {
            guard append(arm, inspecting: subject, asStatement: asStatement, to: &result) else { return nil }
        }

        let missing = cases.filter { !PatternCoverage.coversAll(result.coverage[$0.name] ?? []) }.map { "." + $0.name }
        guard missing.isEmpty || match.arms.last?.patterns.isEmpty == true else {
            errors.report(.missingCases(cases: missing.joined(separator: ", ")), at: match.subject.range)
            return nil
        }

        result.prefix = subject.prefix
        // Even an irrefutable match evaluates its subject and checks that it holds a value.
        if result.branches.count == 1 {
            let read = CheckedExpr(kind: .place(subject.place, .lend), type: subject.type, range: match.subject.range)
            result.prefix.append(.expression(consume read))
        }
        return consume result
    }

    /// Guarded alternatives contribute branches but cannot guarantee coverage.
    private struct Arms: ~Copyable {
        var prefix: [CheckedStmt] = []
        var coverage: [String: [[PatternCoverage]]] = [:]
        var branches: [(CheckedExpr, IfValue.Branch)] = []
    }

    private func append(
        _ arm: borrowing WhenExpr.Arm, inspecting subject: borrowing Subject,
        asStatement: borrowing Bool, to result: inout Arms,
    ) -> Bool {
        if arm.patterns.isEmpty {
            guard var branch = body(arm.body, asStatement: asStatement) else { return false }
            if let move = subject.move { branch.statements.insert(.expression(move), at: 0) }
            result.branches.append((truth, consume branch))
            return true
        }

        let reads = arm.condition.map { BranchUses(of: $0).read } ?? []
        let uses = BranchUses(of: arm.body)
        let onlyInGuard = reads.subtracting(uses.read).subtracting(uses.assigned)
        var signature: [String: RayoType]?
        for expression in arm.patterns {
            guard let pattern = pattern(expression, in: subject.place, of: subject.type) else { return false }
            let bound = pattern.signature
            if let signature, signature != bound {
                errors.report(.differentBindings, at: expression.range)
                return false
            }
            signature = consume bound

            if arm.condition == nil { result.coverage[pattern.name, default: []].append(pattern.parts) }
            guard let test = guarded(pattern, by: arm.condition, reading: reads, inspecting: subject),
                  let branch = selected(arm, pattern, subject, asStatement, onlyInGuard: onlyInGuard)
            else { return false }
            result.branches.append((consume test, consume branch))
        }
        return true
    }

    private var truth: CheckedExpr { CheckedExpr(kind: .boolLiteral(true), type: .bool, range: range) }

    private func subject(of syntax: consuming Expr) -> Subject? {
        guard let value = expressions.value(of: syntax) else { return nil }
        switch value {
        case .typed(let owned):
            if case .consume(let place) = owned.kind, !place.liesInTemporary {
                let read = CheckedExpr(kind: .place(place, .borrow), type: owned.type, range: owned.range)
                guard var subject = held(consume read, kind: .refLet) else { return nil }
                subject.kind = .let
                subject.move = owned
                return subject
            }
            return held(consume owned, kind: .let)
        case .waiting(let mutable as MutablyLentPlace):
            return held(mutable.placeExpression, kind: .var)
        case .waiting(let borrow as LentPlace):
            if borrow.place.liesInTemporary {
                guard var temporary = held(borrow.placeExpression(as: .lend), kind: .let) else { return nil }
                temporary.kind = .refLet
                return temporary
            }
            return held(borrow.placeExpression(as: .borrow), kind: .refLet)
        case .waiting(let bare as BarePlace) where !bare.placeType.isImplicitlyCopyable:
            errors.report(.bareEnumSubject, at: syntax.range)
            return nil
        default:
            guard let settled = expressions.settled(value, toward: nil, at: .operand) else { return nil }
            return held(consume settled, kind: .let)
        }
    }

    private func held(_ value: consuming CheckedExpr, kind: consuming LocalKind) -> Subject? {
        let name = "$subject\(names.locals.count)"
        guard let local = names.declare(name, type: value.type, kind: kind, at: value.range) else { return nil }
        let place = CheckedPlace(root: .local(local, range: value.range))
        let type = value.type
        let binding = CheckedStmt.binding(local, at: value.range, consume value)
        return Subject(place: consume place, type: consume type, prefix: [consume binding], kind: consume kind)
    }

    private func decoded(_ syntax: consuming Expr, of type: borrowing RayoType) -> (String?, [Argument]?) {
        let (callee, arguments): (Expr, [Argument]?) = switch syntax.kind {
        case .call(let called, let parts): (called, parts)
        default: (syntax, nil)
        }

        let name: String? = switch callee.kind {
        case .implicitMember(let member): member
        case .member(let base, let member, _):
            if case .name(let owner) = base.kind, names.type(named: owner) == copy type { member } else { nil }
        default: nil
        }
        return (consume name, consume arguments)
    }

    private func pattern(
        _ syntax: consuming Expr, in place: borrowing CheckedPlace, of type: consuming RayoType,
    ) -> Pattern? {
        let (name, arguments) = decoded(copy syntax, of: type)
        guard let name, case .named(.structure(let id)) = type, let cases = declarations.types.cases(of: id),
              let index = cases.firstIndex(where: { $0.name == name }),
              arguments == nil || arguments?.count == cases[index].fields.count else {
            errors.report(.invalidPattern(name: type.description), at: syntax.range)
            return nil
        }

        let test = tagTest(place, index: index, count: cases.count, at: syntax.range)
        var result = Pattern(test: consume test, name: consume name, index: index, count: cases.count)
        if arguments == nil { result.parts = Array(repeating: .any, count: cases[index].fields.count) }
        for (argument, field) in zip(arguments ?? [], cases[index].fields) {
            let offset = field - cases[index].fields.lowerBound
            if let label = argument.label, label != cases[index].labels[offset] {
                errors.report(.invalidPattern(name: type.description), at: argument.range)
                return nil
            }
            let part = place.appending(.field(field, range: argument.range))
            let fieldType = declarations.types.fields(of: id)[field].type
            guard add(argument.value, at: consume part, of: consume fieldType, to: &result) else { return nil }
        }
        return result
    }

    private func tagTest(
        _ place: borrowing CheckedPlace, index: borrowing Int, count: borrowing Int, at site: consuming SourceRange,
    ) -> CheckedExpr {
        let scalar = EnumCase.tagType(forCount: count)
        let tag = place.appending(.field(0, range: site))
        let actual = CheckedExpr(kind: .place(consume tag, .lend), type: .scalar(scalar), range: site)
        let literal = CheckedExprKind.integerLiteral(Int128(copy index), scalar)
        let expected = CheckedExpr(kind: consume literal, type: actual.type, range: consume site)
        return binary(.equal, consume actual, consume expected)
    }

    private func add(
        _ part: consuming Expr, at place: consuming CheckedPlace, of type: consuming RayoType,
        to pattern: inout Pattern,
    ) -> Bool {
        switch part.kind {
        case .name(let name):
            pattern.parts.append(.any)
            if name != "_" {
                pattern.bindings.append(Binding(name: name, range: part.range, place: place, type: type))
            }
        case .intLiteral, .negativeIntLiteral, .boolLiteral:
            let expected = Expectation(copy type, at: .operand)
            guard let literal = expressions.check(part, expecting: expected) else { return false }
            let read = CheckedExpr(kind: .place(consume place, .lend), type: copy type, range: part.range)
            pattern.test = binary(.and, pattern.test, binary(.equal, consume read, literal))
            switch literal.kind {
            case .boolLiteral(let value): pattern.parts.append(.choice(value ? 1 : 0, of: 2, parts: []))
            case .integerLiteral(let value, let scalar):
                guard case .integer(let width, _) = scalar.kind else { return false }
                pattern.parts.append(.choice(value, of: 1 << width, parts: []))
            default:
                errors.report(.invalidPattern(name: type.description), at: part.range)
                return false
            }
        default:
            guard let nested = self.pattern(part, in: place, of: type) else { return false }
            pattern.test = binary(.and, pattern.test, nested.test)
            pattern.bindings += nested.bindings
            pattern.parts.append(.choice(Int128(nested.index), of: Int128(nested.count), parts: nested.parts))
        }
        return true
    }

    private func binary(
        _ op: consuming CheckedBinaryOperator, _ lhs: consuming CheckedExpr, _ rhs: consuming CheckedExpr,
    ) -> CheckedExpr {
        CheckedExpr(kind: .binary(consume op, consume lhs, consume rhs), type: .bool, range: range)
    }

    private func guarded(
        _ pattern: borrowing Pattern, by condition: consuming Expr?, reading reads: borrowing Set<String>,
        inspecting subject: borrowing Subject,
    ) -> CheckedExpr? {
        guard let condition else { return pattern.test }
        names.enterBlock()
        defer { names.leaveBlock() }
        guard let bindings = bind(pattern.bindings, as: .refLet, reading: copy reads),
              let guardValue = expressions.check(condition, expecting: Expectation(.bool, at: .operand))
        else { return nil }
        // Keep the access live through the last operation of the guard, even when it names no payload.
        guard let result = held(consume guardValue, kind: .let) else { return nil }
        let read = CheckedExpr(kind: .place(subject.place, .lend), type: subject.type, range: condition.range)
        let answer = CheckedExpr(kind: .place(result.place, .copy), type: .bool, range: condition.range)
        let kind = CheckedExprKind.block(statements: bindings + result.prefix + [.expression(read)], value: answer)
        return binary(.and, pattern.test, CheckedExpr(kind: kind, type: .bool, range: condition.range))
    }

    private func bind(
        _ parts: consuming [Binding], as kind: consuming LocalKind, reading reads: borrowing Set<String>? = nil,
    ) -> [CheckedStmt]? {
        var result: [CheckedStmt] = []
        for part in parts {
            guard let local = names.declare(part.name, type: part.type, kind: kind, at: part.range) else { return nil }
            // Every payload is in scope, but a guard borrows only the ones it reads.
            if reads?.contains(part.name) == false { continue }
            let use: PlaceUse = switch kind {
            case .refLet: .borrow
            case .var: .lendForChange
            default: .move
            }
            let value = CheckedExpr(kind: .place(part.place, use), type: part.type, range: part.range)
            result.append(.binding(local, at: part.range, value))
        }
        return result
    }

    private func selected(
        _ arm: borrowing WhenExpr.Arm, _ pattern: borrowing Pattern, _ subject: borrowing Subject,
        _ statement: borrowing Bool, onlyInGuard: borrowing Set<String>,
    ) -> IfValue.Branch? {
        names.enterBlock()
        defer { names.leaveBlock() }
        // Guard-only names still occupy the arm's scope even though no payload needs to move.
        for part in pattern.bindings where onlyInGuard.contains(part.name) {
            guard names.declare(part.name, type: part.type, kind: .refLet, at: part.range) != nil else { return nil }
        }

        var parts = pattern.bindings.filter { !onlyInGuard.contains($0.name) }
        var prefix: [CheckedStmt] = []
        // The guard sees the original place. Only a selected branch can take it over.
        if let move = subject.move {
            if parts.isEmpty {
                prefix = [.expression(move)]
            } else {
                guard let owner = held(move, kind: .let) else { return nil }
                prefix = owner.prefix
                parts = parts.map { part in
                    let path = part.place.steps.dropFirst(subject.place.steps.count)
                    let place = CheckedPlace(root: owner.place.root, steps: Array(path))
                    return Binding(name: part.name, range: part.range, place: place, type: part.type)
                }
            }
        }
        let kind: LocalKind = subject.kind == .let ? .ownedPayload : subject.kind
        guard let bindings = bind(consume parts, as: consume kind),
              var branch = body(arm.body, asStatement: statement) else { return nil }
        branch.statements = prefix + bindings + branch.statements
        return branch
    }

    private func body(_ block: borrowing Block, asStatement: borrowing Bool) -> IfValue.Branch? {
        if copy asStatement {
            let statements = BodyChecker(expressions: expressions).check(copy block)
            return IfValue.Branch(statements: consume statements, end: .void(at: block.closingBrace))
        }
        return IfChecker(expressions: expressions).branch(copy block)
    }

    private func joined(
        _ branches: consuming [(CheckedExpr, IfValue.Branch)], prefix: consuming [CheckedStmt],
    ) -> CheckedValue? {
        guard var tail = branches.last?.1 else { return nil }
        for (condition, branch) in branches.dropLast().reversed() {
            // A suffix in which all paths leave cannot constrain the type of an earlier arm.
            if !branch.end.isReached && !tail.end.isReached {
                let yes = CheckedBranch(statements: branch.statements, value: nil)
                let no = CheckedBranch(statements: tail.statements, value: nil)
                let kind = CheckedExprKind.if(condition: condition, then: yes, otherwise: no)
                let exit = CheckedExpr(kind: kind, type: .void, range: range)
                tail = IfValue.Branch(statements: [.expression(exit)], end: .leaves)
                continue
            }
            let value = IfValue(condition: condition, then: branch, otherwise: tail, range: range, in: declarations)
            tail = IfValue.Branch(statements: [], end: .value(.waiting(value)))
        }
        if let value = tail.end.value {
            return .waiting(BlockValue(statements: prefix + tail.statements, value: value, range: range))
        }
        let empty = IfValue.Branch(statements: [], end: .void(at: range))
        let value = IfValue(condition: truth, then: tail, otherwise: empty, range: range, in: declarations)
        return .waiting(BlockValue(statements: prefix, value: .waiting(value), range: range))
    }
}
