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
    }

    func statement(_ match: WhenExpr) -> CheckedExpr? {
        guard let value = check(match, asStatement: true) else { return nil }
        return expressions.settled(value, expecting: Expectation(.void, at: .statement))
    }

    func check(_ match: WhenExpr, asStatement: Bool) -> CheckedValue? {
        names.enterBlock()
        defer { names.leaveBlock() }
        guard let subject = subject(of: match.subject) else { return nil }
        guard case .named(.structure(let id)) = subject.type, let cases = declarations.types.cases(of: id) else {
            errors.report(.requiresEnum, at: match.subject.range)
            return nil
        }

        var coverage: [String: [[PatternCoverage]]] = [:]
        var branches: [(CheckedExpr, IfValue.Branch)] = []
        for arm in match.arms {
            var signature: [String: RayoType]?
            if arm.patterns.isEmpty {
                guard var branch = body(arm.body, asStatement: asStatement) else { return nil }
                if let move = subject.move { branch.statements.insert(.expression(move), at: 0) }
                branches.append((truth, branch))
            }
            for expression in arm.patterns {
                guard let pattern = pattern(expression, in: subject.place, of: subject.type) else { return nil }
                var bound: [String: RayoType] = [:]
                for binding in pattern.bindings { bound[binding.name] = binding.type }
                if let signature, signature != bound {
                    errors.report(.differentBindings, at: expression.range)
                    return nil
                }
                signature = bound
                if arm.condition == nil { coverage[pattern.name, default: []].append(pattern.parts) }
                guard let test = guarded(pattern, by: arm.condition, inspecting: subject),
                      let branch = selected(arm, pattern, subject, asStatement) else { return nil }
                branches.append((test, branch))
            }
        }
        let missing = cases.filter { !PatternCoverage.coversAll(coverage[$0.name] ?? []) }.map { "." + $0.name }
        guard missing.isEmpty || match.arms.last?.patterns.isEmpty == true else {
            errors.report(.missingCases(cases: missing.joined(separator: ", ")), at: match.subject.range)
            return nil
        }
        var prefix = subject.prefix
        // Even an irrefutable match evaluates its subject and checks that it holds a value.
        if branches.count == 1 {
            let read = CheckedExpr(kind: .place(subject.place, .lend), type: subject.type, range: match.subject.range)
            prefix.append(.expression(read))
        }
        return joined(branches, prefix: prefix)
    }

    private var truth: CheckedExpr { CheckedExpr(kind: .boolLiteral(true), type: .bool, range: range) }

    private func subject(of syntax: Expr) -> Subject? {
        guard let value = expressions.value(of: syntax) else { return nil }
        switch value {
        case .typed(let owned):
            if case .consume(let place) = owned.kind, !place.liesInTemporary {
                let read = CheckedExpr(kind: .place(place, .borrow), type: owned.type, range: owned.range)
                guard var subject = held(read, kind: .refLet) else { return nil }
                subject.kind = .let
                subject.move = owned
                return subject
            }
            return held(owned, kind: .let)
        case .waiting(let mutable as MutablyLentPlace):
            return held(mutable.placeExpression, kind: .var)
        case .waiting(let borrow as LentPlace):
            guard !borrow.place.liesInTemporary else {
                errors.report(.unsupportedLentValue, at: syntax.range)
                return nil
            }
            return held(borrow.placeExpression(as: .borrow), kind: .refLet)
        case .waiting(let bare as BarePlace) where !bare.placeType.isImplicitlyCopyable:
            errors.report(.bareEnumSubject, at: syntax.range)
            return nil
        default:
            guard let settled = expressions.settled(value, toward: nil, at: .operand) else { return nil }
            return held(settled, kind: .let)
        }
    }

    private func held(_ value: CheckedExpr, kind: LocalKind) -> Subject? {
        let name = "$subject\(names.locals.count)"
        guard let local = names.declare(name, type: value.type, kind: kind, at: value.range) else { return nil }
        let place = CheckedPlace(root: .local(local, range: value.range))
        return Subject(place: place, type: value.type, prefix: [.binding(local, at: value.range, value)], kind: kind)
    }

    private func pattern(_ syntax: Expr, in place: CheckedPlace, of type: RayoType) -> Pattern? {
        let callee: Expr
        let arguments: [Argument]?
        if case .call(let called, let parts) = syntax.kind {
            callee = called
            arguments = parts
        } else {
            callee = syntax
            arguments = nil
        }
        let name: String?
        switch callee.kind {
        case .implicitMember(let member): name = member
        case .member(let base, let member, _):
            if case .name(let owner) = base.kind, names.type(named: owner) == type { name = member }
            else { name = nil }
        default: name = nil
        }
        guard let name, case .named(.structure(let id)) = type, let cases = declarations.types.cases(of: id),
              let index = cases.firstIndex(where: { $0.name == name }),
              arguments == nil || arguments?.count == cases[index].fields.count else {
            errors.report(.invalidPattern(name: type.description), at: syntax.range)
            return nil
        }
        let scalar = EnumCase.tagType(forCount: cases.count)
        let tag = place.appending(.field(0, range: syntax.range))
        let actual = CheckedExpr(kind: .place(tag, .lend), type: .scalar(scalar), range: syntax.range)
        let expected = CheckedExpr(kind: .integerLiteral(Int128(index), scalar), type: actual.type, range: syntax.range)
        var result = Pattern(test: binary(.equal, actual, expected), name: name, index: index, count: cases.count)
        if arguments == nil { result.parts = Array(repeating: .any, count: cases[index].fields.count) }
        for (argument, field) in zip(arguments ?? [], cases[index].fields) {
            let offset = field - cases[index].fields.lowerBound
            if let label = argument.label, label != cases[index].labels[offset] {
                errors.report(.invalidPattern(name: type.description), at: argument.range)
                return nil
            }
            let part = place.appending(.field(field, range: argument.range))
            let fieldType = declarations.types.fields(of: id)[field].type
            guard add(argument.value, at: part, of: fieldType, to: &result) else { return nil }
        }
        return result
    }

    private func add(_ part: Expr, at place: CheckedPlace, of type: RayoType, to pattern: inout Pattern) -> Bool {
        switch part.kind {
        case .name(let name):
            pattern.parts.append(.any)
            if name != "_" {
                pattern.bindings.append(Binding(name: name, range: part.range, place: place, type: type))
            }
        case .intLiteral, .negativeIntLiteral, .boolLiteral:
            let expected = Expectation(type, at: .operand)
            guard let literal = expressions.check(part, expecting: expected) else { return false }
            let read = CheckedExpr(kind: .place(place, .lend), type: type, range: part.range)
            pattern.test = binary(.and, pattern.test, binary(.equal, read, literal))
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

    private func binary(_ op: CheckedBinaryOperator, _ lhs: CheckedExpr, _ rhs: CheckedExpr) -> CheckedExpr {
        CheckedExpr(kind: .binary(op, lhs, rhs), type: .bool, range: range)
    }

    private func guarded(_ pattern: Pattern, by condition: Expr?, inspecting subject: Subject) -> CheckedExpr? {
        guard let condition else { return pattern.test }
        names.enterBlock()
        defer { names.leaveBlock() }
        let reads = BranchUses(of: condition).read
        guard let bindings = bind(pattern.bindings.filter { reads.contains($0.name) }, as: .refLet),
              let guardValue = expressions.check(condition, expecting: Expectation(.bool, at: .operand))
        else { return nil }
        // Keep the access live through the last operation of the guard, even when it names no payload.
        guard let result = held(guardValue, kind: .let) else { return nil }
        let read = CheckedExpr(kind: .place(subject.place, .lend), type: subject.type, range: condition.range)
        let answer = CheckedExpr(kind: .place(result.place, .copy), type: .bool, range: condition.range)
        let kind = CheckedExprKind.block(statements: bindings + result.prefix + [.expression(read)], value: answer)
        return binary(.and, pattern.test, CheckedExpr(kind: kind, type: .bool, range: condition.range))
    }

    private func bind(_ parts: [Binding], as kind: LocalKind) -> [CheckedStmt]? {
        var result: [CheckedStmt] = []
        for part in parts {
            guard let local = names.declare(part.name, type: part.type, kind: kind, at: part.range) else { return nil }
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
        _ arm: WhenExpr.Arm, _ pattern: Pattern, _ subject: Subject, _ statement: Bool
    ) -> IfValue.Branch? {
        names.enterBlock()
        defer { names.leaveBlock() }
        let guardReads = arm.condition.map { BranchUses(of: $0).read } ?? []
        let uses = BranchUses(of: arm.body)
        let onlyInGuard = guardReads.subtracting(uses.read).subtracting(uses.assigned)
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
        guard let bindings = bind(parts, as: subject.kind),
              var branch = body(arm.body, asStatement: statement) else { return nil }
        branch.statements = prefix + bindings + branch.statements
        return branch
    }

    private func body(_ block: Block, asStatement: Bool) -> IfValue.Branch? {
        if asStatement {
            let statements = BodyChecker(expressions: expressions).check(block)
            return IfValue.Branch(statements: statements, end: .void(at: block.closingBrace))
        }
        return IfChecker(expressions: expressions).branch(block)
    }

    private func joined(_ branches: [(CheckedExpr, IfValue.Branch)], prefix: [CheckedStmt]) -> CheckedValue? {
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
