import RayoCheckedModule
import RayoDiagnostics
import RayoSource
import RayoSyntax

/// Checks a match in source order, then joins the selected blocks using the same rules as conditional branches.
struct WhenChecker: ~Copyable {
    let expressions: ExpressionChecker
    let range: SourceLocation
    private var names: NameScopes { expressions.names }
    private var declarations: Declarations { expressions.module.declarations }
    private var errors: ErrorList { expressions.module.errors }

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
        let range: SourceLocation
        let place: CheckedPlace
        let type: RayoType
    }

    /// The test that must succeed before the bindings can be used.
    private struct Pattern {
        var test: CheckedExpr
        var bindings: [Binding] = []
        let variant: EnumCaseID
        let count: Int
        var parts: [PatternCoverage] = []
    }

    func statement(_ match: borrowing WhenExpr) -> [CheckedStmt]? {
        // Check the arms, whose values a statement leaves unused.
        guard let arms = check(match, asStatement: true) else {
            return nil
        }

        // The only arm of an exhaustive match always runs, so its moves and assignments are definite.
        if arms.branches.count == 1 {
            return arms.prefix + arms.branches[0].branch.statements
        }

        // Any other match runs the arm its tests select.
        guard let value = joined(arms.branches, prefix: arms.prefix),
              let result = expressions.settled(consume value, expecting: Expectation(.void, at: .statement)) else {
            return nil
        }
        return [.expression(consume result)]
    }

    func value(of match: borrowing WhenExpr) -> CheckedValue? {
        // Check the arms, each of which gives the match a value.
        guard let arms = check(match, asStatement: false) else {
            return nil
        }

        // The match gives the value of the arm its tests select.
        return joined(arms.branches, prefix: arms.prefix)
    }

    /// Checks the subject of `match` and every one of its arms, and gives them where none failed.
    private func check(_ match: borrowing WhenExpr, asStatement: borrowing Bool) -> Arms? {
        // Hold the subject in a scope around the arms.
        names.enterBlock()
        defer { names.leaveBlock() }
        let inspected = enumSubject(of: match.subject)

        // Check each arm in source order. What the patterns match is unknown where the subject failed.
        var result = Arms()
        for arm in match.arms {
            if let (subject, _) = inspected {
                append(arm, inspecting: subject, asStatement: asStatement, to: &result)
            } else {
                _ = bindsValidNames(arm)
                checkUnmatched(arm, asStatement: asStatement)
            }
        }

        // A match that failed gives no value, so the values its other arms end in are settled for their own errors.
        guard let (subject, cases) = inspected,
              covers(cases, with: result, in: match),
              !result.hasFailed else {
            expressions.reportSettlingErrors(of: result.branches.map(\.branch.end.value))
            return nil
        }

        // Even an irrefutable match evaluates its subject and checks that it holds a value.
        result.prefix = subject.prefix
        if result.branches.count == 1 {
            let read = CheckedExpr(
                kind: .place(subject.place, .lend),
                type: subject.type,
                range: match.subject.location,
            )
            result.prefix.append(.expression(consume read))
        }
        return consume result
    }

    /// The subject that `syntax` gives and the cases of its enum, reporting a subject of any other type.
    private func enumSubject(of syntax: borrowing Expr) -> (subject: Subject, cases: [EnumCase])? {
        // A subject that failed was reported.
        guard let subject = subject(of: copy syntax) else {
            return nil
        }

        // Only an enum has cases for the patterns to name.
        guard case .named(.structure(let id)) = subject.type, let cases = declarations.types.cases(of: id) else {
            errors.report(.requiresEnum, at: syntax.location)
            return nil
        }
        return (subject, cases)
    }

    /// Whether `arms`, those of `match`, cover each of `cases`, reporting the ones they don't.
    private func covers(
        _ cases: consuming [EnumCase],
        with arms: borrowing Arms,
        in match: borrowing WhenExpr,
    ) -> Bool {
        // An `else` takes what the patterns leave, and a pattern that failed may have been any case's.
        if arms.hasFailedPattern || match.arms.last?.patterns.isEmpty == true {
            return true
        }

        // Name the cases that no unguarded pattern covers whole.
        let coverage = arms.coverage
        let missing = cases.filter { !PatternCoverage.coversAll(coverage[$0.name] ?? []) }.map { "." + $0.name }
        guard missing.isEmpty else {
            errors.report(.missingCases(cases: missing.joined(separator: ", ")), at: match.subject.location)
            return false
        }
        return true
    }

    /// Guarded alternatives contribute branches but cannot guarantee coverage.
    private struct Arms: ~Copyable {
        var prefix: [CheckedStmt] = []
        var coverage: [String: [[PatternCoverage]]] = [:]
        var branches: [(test: CheckedExpr, branch: IfValue.Branch)] = []

        /// Whether a pattern failed, which leaves unknown what the patterns cover.
        var hasFailedPattern = false
        /// Whether any part of an arm failed, a pattern included.
        var hasFailed = false
    }

    /// Checks `arm`, and adds it to `result`, or marks it there as failed.
    private func append(
        _ arm: borrowing WhenExpr.Arm,
        inspecting subject: borrowing Subject,
        asStatement: borrowing Bool,
        to result: inout Arms,
    ) {
        // An `else` runs whenever no arm before it does.
        if arm.patterns.isEmpty {
            guard var branch = body(arm.body, asStatement: asStatement) else {
                result.hasFailed = true
                return
            }
            if let move = subject.move {
                branch.statements.insert(.expression(move), at: 0)
            }
            result.branches.append((truth, consume branch))
            return
        }

        // Check the names the patterns bind and what each pattern matches, whichever of them fails.
        let bindsValidNames = bindsValidNames(arm)
        let group = alternatives(of: arm, inspecting: subject, recording: &result)

        // An arm whose patterns or names failed still has the rest of it checked.
        guard let group, bindsValidNames else {
            result.hasFailed = true
            checkUnmatched(arm, asStatement: asStatement)
            return
        }

        // Any other arm runs where one of its patterns and its guard hold. Check its body even where the guard failed.
        let reads = arm.condition.map { BranchUses(of: $0).read } ?? []
        let test = guarded(group, by: arm.condition, reading: reads, inspecting: subject)
        let branch = selected(arm, group, subject, asStatement, guardReads: reads)
        guard let test, let branch else {
            result.hasFailed = true
            expressions.reportSettlingErrors(of: [branch?.end.value])
            return
        }
        result.branches.append((test, branch))
    }

    /// Checks the guard and the body of `arm` for their own errors, where its patterns can't say what its names stand
    /// for, so no use of a name is reported.
    private func checkUnmatched(_ arm: borrowing WhenExpr.Arm, asStatement: borrowing Bool) {
        // Declare each name the patterns bind as failed. A name they can't bind stands for what it does outside the
        // match, and where that is nothing, the error of its pattern covers its uses.
        names.enterBlock()
        defer { names.leaveBlock() }
        for name in arm.patterns.flatMap({ $0.patternNames() }) {
            if name.isBound {
                names.declareFailed(name.identifier.text)
            } else {
                names.silenceIfUndeclared(name.identifier.text)
            }
        }

        // Check what the names stand in, and settle the value the body ends in.
        if let condition = arm.condition {
            _ = expressions.check(condition, expecting: Expectation(.bool, at: .operand))
        }
        let branch = body(arm.body, asStatement: asStatement)
        expressions.reportSettlingErrors(of: [branch?.end.value])
    }

    /// Alternatives select different fields but introduce the same names into one guard and body.
    private struct Group {
        let patterns: [Pattern]
        let test: CheckedExpr
    }

    private func alternatives(
        of arm: borrowing WhenExpr.Arm,
        inspecting subject: borrowing Subject,
        recording result: inout Arms,
    ) -> Group? {
        // Check every pattern, whose names must match those of the patterns before it.
        var patterns: [Pattern] = []
        var signature: [String: RayoType]?
        for expression in arm.patterns {
            // Find the case the pattern matches and the parts its names stand for.
            guard let pattern = pattern(expression, in: subject.place, of: subject.type) else {
                result.hasFailedPattern = true
                continue
            }

            // A guard may refuse what its pattern matches, so only an unguarded pattern covers its case.
            if arm.condition == nil {
                result.coverage[pattern.variant.name, default: []].append(pattern.parts)
            }

            // The body reads the same names whichever pattern selects it.
            let bound = boundTypes(of: pattern)
            if let signature, signature != bound {
                errors.report(.differentBindings, at: expression.location)
                continue
            }
            signature = consume bound
            patterns.append(consume pattern)
        }

        // A pattern that failed was reported.
        guard patterns.count == arm.patterns.count, let first = patterns.first else {
            return nil
        }

        // The arm is selected where any of its patterns matches.
        let test = patterns.dropFirst().reduce(first.test) { combinedTest(.or, $0, $1.test) }
        return Group(patterns: consume patterns, test: consume test)
    }

    /// The type of each name `pattern` binds, that of the first where it binds one again.
    private func boundTypes(of pattern: borrowing Pattern) -> [String: RayoType] {
        Dictionary(pattern.bindings.map { ($0.name, $0.type) }, uniquingKeysWith: { first, _ in first })
    }

    /// Whether every name that the patterns of `arm` bind can be declared. Reports each name that a pattern binds
    /// again, and each that a local in scope has, where the arm first writes it.
    private func bindsValidNames(_ arm: borrowing WhenExpr.Arm) -> Bool {
        var areValid = true
        var namesOfArm: Set<String> = []
        for pattern in arm.patterns {
            var namesOfPattern: Set<String> = []
            for name in pattern.patternNames() where name.isBound {
                // A pattern binds each of its names once.
                let identifier = name.identifier
                guard namesOfPattern.insert(identifier.text).inserted else {
                    errors.report(.alreadyDeclared(name: identifier.text), at: identifier.location)
                    areValid = false
                    continue
                }

                // The patterns of an arm bind the same names, so only the first to bind this one looks it up.
                if namesOfArm.insert(identifier.text).inserted,
                   names.isDeclared(identifier.text, reportingRedeclarationAt: identifier.location) {
                    areValid = false
                }
            }
        }
        return areValid
    }

    private var truth: CheckedExpr {
        CheckedExpr(kind: .boolLiteral(true), type: .bool, range: range)
    }

    /// What the match inspects: the value or the place that `syntax` gives it, held for as long as the arms run.
    private func subject(of syntax: consuming Expr) -> Subject? {
        // Check the subject on its own, since how it is written says how the match takes it.
        guard let value = expressions.value(of: syntax) else {
            return nil
        }

        // Hold what it gives: a value, or a reference to a place the match borrows.
        switch value {
        case .typed(let owned):
            return subject(taking: consume owned)
        case .waiting(let mutable as MutablyLentPlace):
            return held(mutable.placeExpression, kind: .refVar)
        case .waiting(let borrow as LentPlace):
            return subject(borrowing: borrow)
        case .waiting(let bare as BarePlace):
            let position = Position.matchSubject(borrowAllowed(for: bare.place))
            return expressions.given(bare, to: position).flatMap { held($0, kind: .let) }
        default:
            return expressions.settled(value, toward: nil, at: .matchSubject(.none)).flatMap { held($0, kind: .let) }
        }
    }

    /// The subject of a match that takes `owned`. A value that moves out of a place stays there while the arms are
    /// tested, and moves into the arm they select.
    private func subject(taking owned: consuming CheckedExpr) -> Subject? {
        // Hold a value that moves out of no place.
        guard case .consume(let place) = owned.kind, !place.liesInTemporary else {
            return held(consume owned, kind: .let)
        }

        // The arm takes the whole value onto the stack, so check that it fits there.
        guard let owned = declarations.fittingOnStack(owned, reporting: errors) else {
            return nil
        }

        // Test the value where it lies.
        let read = CheckedExpr(kind: .place(place, .borrow), type: owned.type, range: owned.range)
        guard var subject = held(consume read, kind: .refLet) else {
            return nil
        }

        // The selected arm then owns what it takes from the value.
        subject.kind = .let
        subject.move = consume owned
        return subject
    }

    /// The subject of a match that borrows what `borrow` lends. A temporary has no place of its own to stay in, so the
    /// match holds it, and still lends its parts to the arms.
    private func subject(borrowing borrow: borrowing LentPlace) -> Subject? {
        // Refer to a place that lasts as long as the match.
        guard borrow.place.liesInTemporary else {
            return held(borrow.placeExpression(as: .borrow), kind: .refLet)
        }

        // Hold a temporary, and lend its parts as a borrowed place's are lent.
        var temporary = held(borrow.placeExpression(as: .lend), kind: .let)
        temporary?.kind = .refLet
        return temporary
    }

    private func borrowAllowed(for place: borrowing CheckedPlace) -> Position.MatchBorrow {
        let rules = MutablyLentPlaceRules(expressions: expressions, isLentForAddress: false)
        return rules.refusal(toLend: place) == nil ? .mutable : .shared
    }

    /// Declares a hidden local of `kind` for `value`: one that holds the value, or a reference to the place it names.
    private func held(_ value: consuming CheckedExpr, kind: consuming LocalKind) -> Subject? {
        // Declare the local under a name that no source can write, checking that it fits on the stack where it holds
        // the value itself. A reference leaves the value in its place, however large it is.
        let name = "$subject\(names.locals.count)"
        let declared = switch copy kind {
        case .refLet, .refVar:
            names.declare(name, type: value.type, kind: copy kind, at: value.range)
        case .let,
            .var,
            .ownedPayload,
            .parameter:
            names.declare(name, holding: value.type, givenAt: value.range, kind: copy kind, at: value.range)
        }
        guard let local = declared else {
            return nil
        }

        // Inspect the local in place of the value from here on.
        let place = CheckedPlace(root: .local(local, range: value.range))
        let type = value.type
        let binding = CheckedStmt.binding(local, at: value.range, consume value)
        return Subject(place: consume place, type: consume type, prefix: [consume binding], kind: consume kind)
    }

    private func decoded(_ syntax: consuming Expr, of type: borrowing RayoType) -> (String?, [Argument]?) {
        // Separate the payload's patterns from the case.
        let (callee, arguments): (Expr, [Argument]?) = switch syntax.unparenthesized.kind {
        case .call(let called, let parts):
            (called, parts)
        default:
            (syntax, nil)
        }

        // Find the name of the case, which may follow the enum's own.
        let name: String? = switch callee.unparenthesized.kind {
        case .name(.implicit, let member):
            member.text
        case .name(.explicit(let base), let member):
            if names.type(namedBy: base) == copy type {
                member.text
            } else {
                nil
            }
        default:
            nil
        }
        return (consume name, consume arguments)
    }

    private func pattern(
        _ syntax: consuming Expr,
        in place: borrowing CheckedPlace,
        of type: consuming RayoType,
    ) -> Pattern? {
        // Find the case the pattern names, which must hold as many values as the pattern has parts.
        let (name, arguments) = decoded(copy syntax, of: type)
        guard let name, case .named(.structure(let id)) = type, let cases = declarations.types.cases(of: id),
              case .statics(let statics)? = declarations.typeMember(named: name, of: copy type),
              let found = statics.enumCase,
              arguments == nil || arguments?.count == found.declared.fields.count else {
            reportInvalidPattern(at: syntax.location, naming: name, in: type)
            return nil
        }

        // Test that the value is of the case.
        let variant = EnumCaseID(index: found.index, name: consume name)
        let scalar = EnumCase.tagType(forCount: cases.count)
        let actual = CheckedExpr(kind: .discriminant(copy place), type: .scalar(scalar), range: syntax.location)
        let tag = CheckedExpr(kind: .caseTag(variant, scalar), type: .scalar(scalar), range: syntax.location)
        let test = equality(consume actual, consume tag, at: syntax.location)
        var result = Pattern(test: consume test, variant: variant, count: cases.count)

        // A case written without its payload matches any payload.
        if arguments == nil {
            result.parts = Array(repeating: .any, count: found.declared.fields.count)
        }

        // Match each value of the payload against its part, checking every part even where one fails.
        var hasFailed = false
        for (argument, field) in zip(arguments ?? [], found.declared.fields) {
            // A label the pattern writes must be the one the case declares there.
            let offset = field - found.declared.fields.lowerBound
            if let label = argument.label, label != found.declared.labels[offset] {
                errors.report(.invalidPattern(name: type.description), at: argument.location)
                hasFailed = true
                continue
            }

            // Match the part where it lies in the subject.
            let part = place.appending(.payload(variant, offset, range: argument.location))
            let fieldType = declarations.types.fields(of: id)[field].type
            if !add(argument.value, at: consume part, of: consume fieldType, to: &result) {
                hasFailed = true
            }
        }
        return hasFailed ? nil : result
    }

    /// Reports a pattern, written at `range`, that matches no case of `type`, unless it names one that failed to parse,
    /// which was reported there.
    private func reportInvalidPattern(
        at range: borrowing SourceLocation,
        naming name: borrowing String?,
        in type: borrowing RayoType,
    ) {
        if let name = copy name, case .failed? = declarations.typeMember(named: name, of: copy type) {
            errors.taints.taint()
        } else {
            errors.report(.invalidPattern(name: type.description), at: copy range)
        }
    }

    private func add(
        _ part: consuming Expr,
        at place: consuming CheckedPlace,
        of type: consuming RayoType,
        to pattern: inout Pattern,
    ) -> Bool {
        switch part.unparenthesized.kind {
        // A name matches any value, and stands for it unless it is `_`.
        case .name(.unqualified, let identifier):
            pattern.parts.append(.any)
            let name = identifier.text
            if name != "_" {
                pattern.bindings.append(Binding(name: name, range: part.location, place: place, type: type))
            }
        // A literal matches the value it is equal to.
        case .boolLiteral,
            _ where part.isIntegerLiteral:
            // The literal must be a value of the part's type.
            let expected = Expectation(copy type, at: .operand)
            guard let literal = expressions.check(part, expecting: expected) else {
                return false
            }

            // Test that the part is equal to it.
            let read = CheckedExpr(kind: .place(consume place, .lend), type: copy type, range: part.location)
            pattern.test = combinedTest(.and, pattern.test, equality(consume read, literal, at: range))

            // Record which of the type's values it covers.
            switch literal.kind {
            case .boolLiteral(let value):
                pattern.parts.append(.choice(value ? 1 : 0, of: 2, parts: []))
            case .integerLiteral(let value, let scalar):
                guard case .integer(let width, _) = scalar.kind else {
                    return false
                }
                pattern.parts.append(.choice(value, of: 1 << width, parts: []))
            default:
                errors.report(.invalidPattern(name: type.description), at: part.location)
                return false
            }
        // Any other part is the pattern of an enum the payload holds.
        default:
            // Check the pattern where the part lies.
            guard let nested = self.pattern(part, in: place, of: type) else {
                return false
            }

            // Add its test, its names and the case it covers to those of the pattern around it.
            pattern.test = combinedTest(.and, pattern.test, nested.test)
            pattern.bindings += nested.bindings
            pattern.parts.append(.choice(Int128(nested.variant.index), of: Int128(nested.count), parts: nested.parts))
        }
        return true
    }

    /// The test that `value` equals `expected`, which the source gives at `range`.
    private func equality(
        _ value: consuming CheckedExpr,
        _ expected: consuming CheckedExpr,
        at range: consuming SourceLocation,
    ) -> CheckedExpr {
        CheckedExpr(kind: .binary(.comparison(.equal), consume value, consume expected), type: .bool, range: range)
    }

    /// The test that `op` makes of `first` and `second`, which runs `second` only where `first` doesn't decide it.
    private func combinedTest(
        _ op: consuming ShortCircuitOperator,
        _ first: consuming CheckedExpr,
        _ second: consuming CheckedExpr,
    ) -> CheckedExpr {
        CheckedExpr(kind: .shortCircuit(consume op, consume first, consume second), type: .bool, range: range)
    }

    private func guarded(
        _ group: borrowing Group,
        by condition: consuming Expr?,
        reading reads: borrowing Set<String>,
        inspecting subject: borrowing Subject,
    ) -> CheckedExpr? {
        // An arm with no guard runs wherever one of its patterns matches.
        guard let condition else {
            return group.test
        }

        // Check the guard, which reads the parts it names where they lie, in a scope of its own.
        names.enterBlock()
        defer { names.leaveBlock() }
        guard let bindings = bind(group, as: .refLet, using: reads),
              let guardValue = expressions.check(condition, expecting: Expectation(.bool, at: .operand)),
              let result = held(consume guardValue, kind: .let) else {
            return nil
        }

        // Test the guard once a pattern matches.
        let scope = CheckedStmt.guardScope(subject: subject.place, statements: bindings + result.prefix)
        let answer = CheckedExpr(kind: .place(result.place, .copy), type: .bool, range: condition.location)
        let kind = CheckedExprKind.block(statements: [consume scope], value: consume answer)
        let passes = CheckedExpr(kind: consume kind, type: .bool, range: condition.location)
        return combinedTest(.and, group.test, consume passes)
    }

    private func selected(
        _ arm: borrowing WhenExpr.Arm,
        _ group: borrowing Group,
        _ subject: borrowing Subject,
        _ statement: borrowing Bool,
        guardReads: borrowing Set<String>,
    ) -> IfValue.Branch? {
        // Leave out the names that only the guard reads, which it bound in its own scope.
        let uses = BranchUses(of: arm.body)
        let onlyInGuard = (copy guardReads).subtracting(uses.read).subtracting(uses.assigned)
        let used = Set(group.patterns[0].bindings.map(\.name)).subtracting(onlyInGuard)

        // Check the body after the parts it names, in one scope.
        names.enterBlock()
        defer { names.leaveBlock() }
        let kind: LocalKind = subject.kind == .let ? .ownedPayload : subject.kind
        guard let bindings = bind(group, as: consume kind, using: used, moving: subject.move),
              var branch = body(arm.body, asStatement: statement) else {
            return nil
        }
        branch.statements = bindings + branch.statements
        return branch
    }

    /// Reserve all names in the scope, but only take the payloads that this part of the arm uses.
    private func bind(
        _ group: borrowing Group,
        as kind: consuming LocalKind,
        using used: borrowing Set<String>,
        moving move: consuming CheckedExpr? = nil,
    ) -> [CheckedStmt]? {
        // Declare every name, and keep the locals of those used.
        var locals: [String: LocalID] = [:]
        for part in group.patterns[0].bindings {
            guard let local = names.declare(part.name, type: part.type, kind: kind, at: part.range) else {
                return nil
            }
            if used.contains(part.name) {
                locals[part.name] = local
            }
        }
        if locals.isEmpty {
            return move.map { [.expression($0)] } ?? []
        }

        // Declare a local to hold a consumed subject, which each pattern's branch moves in before it binds the names.
        var owner: Subject?
        if let move {
            guard let held = held(consume move, kind: .let) else {
                return nil
            }
            owner = consume held
        }

        // Take each part as the arm's names hold it.
        let use: PlaceUse = switch kind {
        case .refLet:
            .borrow
        case .refVar:
            .lendForChange
        default:
            .move
        }

        // Tests only read the held subject. Select the fields before moving it into the winning branch.
        var tail: [CheckedStmt] = []
        for pattern in group.patterns.reversed() {
            // Bind each name to its part, as this pattern places it.
            var bindings = owner?.prefix ?? []
            for part in pattern.bindings {
                guard let local = locals[part.name] else {
                    continue
                }
                let root = owner?.place.root ?? part.place.root
                let place = CheckedPlace(root: consume root, steps: part.place.steps)
                let value = CheckedExpr(kind: .place(consume place, use), type: part.type, range: part.range)
                bindings.append(.binding(local, at: part.range, consume value))
            }

            // The last pattern needs no test, since one of them matched.
            if tail.isEmpty {
                tail = consume bindings
                continue
            }

            // Any other binds its parts where it matches, and leaves the rest to the patterns after it.
            let yes = CheckedBranch(statements: consume bindings, value: nil)
            let no = CheckedBranch(statements: consume tail, value: nil)
            let choice = CheckedExprKind.if(condition: pattern.test, then: consume yes, otherwise: consume no)
            tail = [.expression(CheckedExpr(kind: consume choice, type: .void, range: range))]
        }
        return tail
    }

    private func body(_ block: borrowing Block, asStatement: borrowing Bool) -> IfValue.Branch? {
        // A statement's arm gives no value.
        if copy asStatement {
            let statements = BodyChecker(expressions: expressions).check(copy block)
            return IfValue.Branch(statements: consume statements, end: .void(at: block.closingBrace))
        }

        // An arm of a match used for its value ends in one as an `if`'s branch does.
        return IfChecker(expressions: expressions).branch(copy block)
    }

    private func joined(
        _ branches: consuming [(test: CheckedExpr, branch: IfValue.Branch)],
        prefix: consuming [CheckedStmt],
    ) -> CheckedValue? {
        // Join the arms into one branch.
        guard let result = folded(consume branches) else {
            return nil
        }

        // Run the subject's statements before it, and give the value it ends in.
        let statements = prefix + result.statements
        return switch result.end {
        case .value(let value):
            .waiting(BlockValue(statements: consume statements, value: consume value, range: range))
        case .leaves:
            .waiting(ExitingMatch(statements: consume statements, range: range))
        case .void:
            .typed(CheckedExpr(kind: .block(statements: consume statements, value: nil), type: .void, range: range))
        }
    }

    /// Build the match from the last arm back so each failed test leads to the remaining arms.
    private func folded(_ branches: consuming [(test: CheckedExpr, branch: IfValue.Branch)]) -> IfValue.Branch? {
        // The last arm runs where every test before it fails.
        var remaining = consume branches
        guard var tail = remaining.popLast()?.branch else {
            return nil
        }

        // Each arm before it runs where its test holds, and leads to the arms joined so far where it fails.
        while let (condition, branch) = remaining.popLast() {
            // A suffix in which all paths leave cannot constrain the type of an earlier arm.
            if !branch.end.isReached && !tail.end.isReached {
                let yes = CheckedBranch(statements: branch.statements, value: nil)
                let no = CheckedBranch(statements: tail.statements, value: nil)
                let kind = CheckedExprKind.if(condition: consume condition, then: consume yes, otherwise: consume no)
                let exit = CheckedExpr(kind: consume kind, type: .void, range: range)
                tail = IfValue.Branch(statements: [.expression(consume exit)], end: .leaves)
                continue
            }

            // Any other pair gives the value of the arm that runs.
            let value = IfValue(
                condition: consume condition,
                then: consume branch,
                otherwise: consume tail,
                range: range,
                in: declarations,
            )
            tail = IfValue.Branch(statements: [], end: .value(.waiting(consume value)))
        }
        return consume tail
    }
}

/// A name that a pattern writes, apart from the names of its cases.
private struct PatternName {
    let identifier: Identifier
    /// Whether the name stands where a pattern binds one: bare, inside a case's payload.
    let isBound: Bool
}

private extension Expr {
    /// The names that this expression writes as a pattern, or as a part of a payload, whether or not the pattern is
    /// valid.
    func patternNames(insidePayload: borrowing Bool = false) -> [PatternName] {
        switch unparenthesized.kind {
        case .name(.unqualified, let identifier):
            identifier.text == "_" ? [] : [PatternName(identifier: identifier, isBound: insidePayload)]
        // Only a case has a payload.
        case .call(let callee, let arguments) where callee.unparenthesized.unqualifiedName == nil:
            arguments.flatMap { $0.value.patternNames(insidePayload: true) }
        // Any other expression, such as a name with a mark, binds none of the names in it.
        default:
            children.flatMap { child -> [PatternName] in
                guard case .expression(let part) = child else {
                    return []
                }
                return part.patternNames()
            }
        }
    }
}
