import RayoCheckedModule
import RayoDiagnostics
import RayoSource
import RayoSyntax

/// Checks a match in source order. Its arms then agree on a type as the branches of an `if` do.
struct WhenChecker: ~Copyable {
    let expressions: ExpressionChecker
    let range: SourceLocation
    private var names: NameScopes { expressions.names }
    private var declarations: Declarations { expressions.module.declarations }
    private var errors: BodyErrors { expressions.errors }
    private var holder: SubjectHolder { SubjectHolder(expressions: expressions, position: Position.matchSubject) }

    /// What the match inspects, held while its arms are tested, and where a selected arm finds its parts.
    private struct Subject {
        var held: HeldSubject
        var source: PartSource
    }

    /// Where the names of a selected arm find their parts of the subject.
    private enum PartSource {
        /// In what the match holds.
        case held
        /// In the value of a consumed place, which the expression moves into the arm. The tests leave it where it lies.
        case moved(CheckedExpr)
        /// In the `self` of a `deinit` that takes it apart. The rest of its parts stay there until the `deinit` ends.
        case selfOfDeinit(CheckedPlace)
    }

    /// How an arm takes the subject once it is selected.
    private struct Selection {
        let subject: HeldSubject
        let source: PartSource
        /// Whether the value of a subject that the match owns stays whole until the arm ends.
        let keepsWhole: Bool
    }

    /// A name introduced by a payload pattern.
    private struct Binding {
        let name: String
        let range: SourceLocation
        let place: CheckedPlace
        let type: RayoType
    }

    /// The values that a pattern takes, and the names it gives to their parts.
    private struct Pattern {
        var taken: CheckedPattern
        var bindings: [Binding] = []
        let variant: EnumCaseID
        let count: Int
        var parts: [PatternCoverage] = []
    }

    /// What an arm takes of the subject once it is selected.
    private struct Taking {
        /// Moves a consumed subject into a hidden local, where the names take their parts out of it, or nil where they
        /// take none, or take them from the subject itself.
        var owner: CheckedStmt?
        /// The declarations of the names that the body uses, those of each pattern apart.
        var names: [[CheckedStmt]]
        /// What the body runs before its own statements, whichever pattern selects it.
        var shared: [CheckedStmt] = []
    }

    /// An arm's body, and what it takes of the subject.
    private struct SelectedArm {
        let owner: CheckedStmt?
        let names: [[CheckedStmt]]
        let branch: BranchedValue.Branch
        let keepsSubject: Bool
    }

    func statement(_ match: borrowing WhenExpr) -> CheckedStmt? {
        // Check the arms, whose values a statement leaves unused.
        guard let value = check(match, asStatement: true) else {
            return nil
        }

        // Run the arm that takes the subject.
        let result = expressions.settled(.waiting(.branched(value)), expecting: Expectation(.void, at: .statement))
        return result.map { .expression($0) }
    }

    func value(of match: borrowing WhenExpr) -> CheckedValue? {
        check(match, asStatement: false).map { .waiting(.branched($0)) }
    }

    /// Checks the subject of `match` and every one of its arms, and gives the match where none failed, with the value
    /// each arm ends in left to wait for the match's position.
    private func check(_ match: borrowing WhenExpr, asStatement: borrowing Bool) -> BranchedValue? {
        // Hold the subject in a scope around the arms.
        names.enterBlock()
        defer { names.leaveBlock() }
        let inspected = enumSubject(of: match.subject)

        // The parser reported an arm that failed. It leaves the match without a value, and may have taken any case.
        var result = Arms()
        if match.hasFailedArm {
            errors.taint()
            result.hasFailedPattern = true
            result.hasFailed = true
        }

        // Check each arm in source order. What the patterns match is unknown where the subject failed.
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
            expressions.reportSettlingErrors(of: result.branches.map(\.end.value))
            return nil
        }

        // The arms before the last leave only values that it takes, so its guard decides nothing.
        var tests = result.tests
        if let last = tests.popLast() {
            tests.append(withoutGuard(last))
        }
        return BranchedValue(
            choice: .match(subject: subject.held.local, value: subject.held.value, tests: tests),
            branches: result.branches,
            range: range,
            in: declarations,
        )
    }

    /// `test` with neither its guard nor the names that only the guard reads.
    private func withoutGuard(_ test: borrowing CheckedArmTest) -> CheckedArmTest {
        // Keep each pattern and what it names for the body.
        let alternatives = test.alternatives.map {
            CheckedAlternative(pattern: $0.pattern, guardNames: [], owner: $0.owner, bodyNames: $0.bodyNames)
        }
        return CheckedArmTest(alternatives: alternatives, condition: nil, keepsSubject: test.keepsSubject)
    }

    /// The subject that `syntax` gives and the cases of its enum, reporting a subject of any other type.
    private func enumSubject(of syntax: borrowing Expr) -> (subject: Subject, cases: [EnumCase])? {
        // A subject that failed was reported.
        guard let subject = subject(of: copy syntax) else {
            return nil
        }

        // Only an enum has cases for the patterns to name.
        guard let enumeration = declarations.types.enumeration(subject.held.type) else {
            errors.report(.requiresEnum, at: syntax.location)
            return nil
        }
        return (subject, enumeration.cases)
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
        var coverage: [String: [[PatternCoverage]]] = [:]
        /// What selects each arm, and what the arm runs then.
        var tests: [CheckedArmTest] = []
        var branches: [BranchedValue.Branch] = []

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
            if case .moved(let move) = subject.source {
                branch.statements.insert(.expression(move), at: 0)
            }
            result.tests.append(CheckedArmTest(alternatives: [], condition: nil))
            result.branches.append(consume branch)
            return
        }

        // Check the names the patterns bind and what each pattern matches, whichever of them fails.
        let bindsValidNames = bindsValidNames(arm)
        let patterns = alternatives(of: arm, inspecting: subject, recording: &result)

        // An arm whose patterns or names failed still has the rest of it checked.
        guard let patterns, bindsValidNames else {
            result.hasFailed = true
            checkUnmatched(arm, asStatement: asStatement)
            return
        }

        // Any other arm runs where one of its patterns and its guard hold. Check its body even where the guard failed.
        let reads = arm.condition.map { BranchUses(of: $0).readOrCalled } ?? []
        let asked = asked(of: arm, selectedBy: patterns, reading: reads)
        let selected = selected(arm, by: patterns, subject, asStatement, guardReads: reads)
        guard let asked, let selected else {
            result.hasFailed = true
            expressions.reportSettlingErrors(of: [selected?.branch.end.value])
            return
        }

        // Keep what each pattern names beside it.
        let alternatives = patterns.indices.map { index in
            CheckedAlternative(
                pattern: patterns[index].taken,
                guardNames: asked.names[index],
                owner: selected.owner,
                bodyNames: selected.names[index],
            )
        }
        result.tests.append(CheckedArmTest(
            alternatives: alternatives,
            condition: asked.condition,
            keepsSubject: selected.keepsSubject,
        ))
        result.branches.append(selected.branch)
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

    /// The patterns of `arm`, which take different parts of `subject` but give the same names to its one guard and
    /// body, or nil where one failed. `result` records what they cover.
    private func alternatives(
        of arm: borrowing WhenExpr.Arm,
        inspecting subject: borrowing Subject,
        recording result: inout Arms,
    ) -> [Pattern]? {
        // Check every pattern, whose names must match those of the patterns before it.
        var patterns: [Pattern] = []
        var signature: [String: RayoType]?
        for expression in arm.patterns {
            // Find the case the pattern matches and the parts its names stand for.
            guard let pattern = pattern(expression, in: subject.held.place, of: subject.held.type) else {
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
        return patterns.count == arm.patterns.count ? patterns : nil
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

    /// What the match inspects: the value or the place that `syntax` gives it, held for as long as the arms run.
    private func subject(of syntax: consuming Expr) -> Subject? {
        // Check the subject on its own, since how it is written says how the match takes it.
        guard let value = expressions.value(of: syntax) else {
            return nil
        }

        // The tests leave a value that moves out of a place where it lies.
        if let (owned, place) = placeMove(in: value), !place.liesInTemporary {
            return subject(moving: owned, outOf: place)
        }

        // Hold what any other gives: a value, or a reference to a place the match borrows.
        return holder.subject(giving: value).map { Subject(held: $0, source: .held) }
    }

    /// The `consume` that `value` is, alone or inside `unsafe` blocks that run no statements, and the place it moves
    /// the value out of. Nil for any other value.
    private func placeMove(in value: borrowing CheckedValue) -> (owned: CheckedExpr, place: CheckedPlace)? {
        switch copy value {
        case .typed(let owned):
            if case .consume(let place) = owned.kind {
                (owned, place)
            } else {
                nil
            }
        case .waiting(.block(let block)) where block.statements.isEmpty:
            placeMove(in: block.value).map { (block.block(giving: $0.owned), $0.place) }
        case .waiting:
            nil
        }
    }

    /// The subject of a match that takes `owned`, which moves out of `place`. The value stays there while the arms are
    /// tested, and moves into the arm they select.
    private func subject(moving owned: consuming CheckedExpr, outOf place: consuming CheckedPlace) -> Subject? {
        // The arm takes the whole value onto the stack, so check that it fits there.
        guard let owned = declarations.fittingOnStack(owned, reporting: errors) else {
            return nil
        }

        // Test the value where it lies.
        let read = CheckedExpr(kind: .place(copy place, .borrow), type: owned.type, range: owned.range)
        guard var held = holder.held(consume read, kind: .refLet) else {
            return nil
        }

        // The selected arm then owns what it takes from the value, which a running `deinit` keeps in its `self`.
        held.partUse = .move
        return Subject(held: held, source: isSelfOfDeinit(place) ? .selfOfDeinit(place) : .moved(owned))
    }

    /// Whether `place` is the whole value that a running `deinit` is destroying.
    private func isSelfOfDeinit(_ place: borrowing CheckedPlace) -> Bool {
        guard case .local(let local, _) = place.root, place.steps.isEmpty else {
            return false
        }
        return names[local].kind == .deinitSelf
    }

    /// The case that `syntax`, a pattern for a value of `type`, names, or nil where it names none, and the patterns it
    /// writes for the case's payload, or nil where it leaves them out.
    private func decoded(_ syntax: consuming Expr, of type: borrowing RayoType) -> (String?, [Argument]?) {
        // Separate the payload's patterns from the case. An empty list, which the parser reported, stands for none.
        let (callee, arguments): (Expr, [Argument]?) = switch syntax.unparenthesized.kind {
        case .call(let called, let parts):
            (called, parts.isEmpty ? nil : parts)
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
        guard let name, let enumeration = declarations.types.enumeration(type),
              case .statics(let statics)? = declarations.typeMember(named: name, of: copy type),
              let found = statics.enumCase,
              arguments == nil || arguments?.count == found.declared.payload.count else {
            reportInvalidPattern(syntax, naming: name, in: type)
            return nil
        }

        // Take the values of the case, whatever its payload holds where the pattern leaves it out.
        let variant = EnumCaseID(index: found.index, name: consume name)
        let payload = found.declared.payload
        var result = Pattern(taken: .any, variant: variant, count: enumeration.cases.count)
        var taken: [CheckedPattern] = []
        if arguments == nil {
            result.parts = Array(repeating: .any, count: payload.count)
            taken = Array(repeating: .any, count: payload.count)
        }

        // Match each value of the payload against its part, checking every part even where one fails.
        var hasFailed = false
        for (position, (argument, value)) in zip(arguments ?? [], payload).enumerated() {
            // A label the pattern writes must be the one the case declares there.
            if let label = argument.label, label != value.label {
                errors.report(.invalidPattern(type: declarations.typeName(of: type)), at: argument.location)
                hasFailed = true
                continue
            }

            // Match the part where it lies in the subject.
            let part = place.appending(.payload(variant, position, range: argument.location))
            if let part = add(argument.value, at: consume part, of: value.type, to: &result) {
                taken.append(part)
            } else {
                hasFailed = true
            }
        }

        // The pattern takes a value where every part takes its own.
        result.taken = .enumCase(variant, tag: enumeration.tag, payload: taken, range: syntax.location)
        return hasFailed ? nil : result
    }

    /// Reports `pattern`, which names `name` and matches no case of `type`, unless a declaration of the name, or of the
    /// type that the pattern writes before it, failed, which was reported there.
    private func reportInvalidPattern(
        _ pattern: borrowing Expr,
        naming name: borrowing String?,
        in type: borrowing RayoType,
    ) {
        // Look for a member of the name, and for the type before it.
        let namesFailedMember = if let name = copy name,
                                   case .failed? = declarations.typeMember(named: name, of: copy type) {
            true
        } else {
            false
        }
        let namesFailedType = qualifier(of: pattern).map { names.isFailedName($0) } ?? false

        // Neither error says more than the one at the declaration.
        if namesFailedMember || namesFailedType {
            errors.taint()
        } else {
            errors.report(.invalidPattern(type: declarations.typeName(of: type)), at: pattern.location)
        }
    }

    /// The expression that `pattern` writes before the `.` of the case it names, or nil where it writes none.
    private func qualifier(of pattern: borrowing Expr) -> Expr? {
        // A pattern with a payload calls the case.
        let callee = if case .call(let called, _) = pattern.unparenthesized.kind {
            called
        } else {
            copy pattern
        }

        // The case may follow the enum's own name.
        guard case .name(.explicit(let base), _) = callee.unparenthesized.kind else {
            return nil
        }
        return base
    }

    /// Checks `part`, a part of a pattern, against the value of `type` in `place`, and adds the names it gives and the
    /// values it covers to `pattern`. Returns the values it takes, or nil after reporting a part that is no pattern.
    private func add(
        _ part: consuming Expr,
        at place: consuming CheckedPlace,
        of type: consuming RayoType,
        to pattern: inout Pattern,
    ) -> CheckedPattern? {
        switch part.unparenthesized.kind {
        // A name matches any value, and stands for it unless it is `_`.
        case .name(.unqualified, let identifier):
            pattern.parts.append(.any)
            let name = identifier.text
            if name != "_" {
                pattern.bindings.append(Binding(name: name, range: part.location, place: place, type: type))
            }
            return .any
        // A literal matches the value it is equal to.
        case .boolLiteral,
            _ where part.numberLiteral != nil:
            return addLiteral(part, of: type, to: &pattern)
        // Any other part is the pattern of an enum the payload holds.
        default:
            // Check the pattern where the part lies.
            guard let nested = self.pattern(part, in: place, of: type) else {
                return nil
            }

            // Add its names and the case it covers to those of the pattern around it.
            pattern.bindings += nested.bindings
            pattern.parts.append(.choice(Int128(nested.variant.index), of: Int128(nested.count), parts: nested.parts))
            return nested.taken
        }
    }

    /// Checks `part`, a literal in a pattern, against a value of `type`, and adds what it covers to `pattern`. Returns
    /// the value it takes, or nil after reporting a literal of another type.
    private func addLiteral(
        _ part: borrowing Expr,
        of type: borrowing RayoType,
        to pattern: inout Pattern,
    ) -> CheckedPattern? {
        // No pattern compares floats, whether the literal or the part is one.
        guard part.numberLiteral != .float, !type.isFloatingPoint else {
            errors.report(.floatPattern, at: part.location)
            return nil
        }

        // The literal must be a value of the part's type.
        guard let literal = expressions.check(copy part, expecting: Expectation(copy type, at: .operand)) else {
            return nil
        }

        // Record which of the type's values it covers.
        switch literal.kind {
        case .boolLiteral(let value):
            pattern.parts.append(.choice(value ? 1 : 0, of: 2, parts: []))
            return .bool(value, range: part.location)
        case .integerLiteral(let value, let scalar):
            guard case .integer(let width, _) = scalar.kind else {
                return nil
            }
            pattern.parts.append(.choice(value, of: 1 << width, parts: []))
            return .integer(value, scalar, range: part.location)
        default:
            errors.report(.invalidPattern(type: declarations.typeName(of: type)), at: part.location)
            return nil
        }
    }

    /// Checks the guard of `arm`, and gives it with the declarations of the names it `reads`, those of each of
    /// `patterns` apart, or nil where it failed. An arm without a guard asks nothing and declares nothing.
    private func asked(
        of arm: borrowing WhenExpr.Arm,
        selectedBy patterns: borrowing [Pattern],
        reading reads: borrowing Set<String>,
    ) -> (names: [[CheckedStmt]], condition: CheckedExpr?)? {
        // An arm with no guard runs wherever one of its patterns matches.
        guard let condition = arm.condition else {
            return (patterns.map { _ in [] }, nil)
        }

        // Check the guard, which reads the parts it names where they lie, in a scope of its own.
        names.enterBlock()
        defer {
            names.leaveBlock()
        }
        let declared = declareNames(of: patterns, using: reads) { name in
            names.declare(name.name, type: name.type, kind: .refLet, at: name.range)
        }
        guard let locals = declared,
              let checked = expressions.check(condition, expecting: Expectation(.bool, at: .operand)) else {
            return nil
        }
        return (patterns.map { bindings(of: $0, to: locals, by: .borrow) }, checked)
    }

    /// Checks the body of `arm`, and gives it with the declarations of the names it uses, those of each of `patterns`
    /// apart, or nil where it failed. `guardReads` holds the names that the guard reads.
    private func selected(
        _ arm: borrowing WhenExpr.Arm,
        by patterns: borrowing [Pattern],
        _ subject: borrowing Subject,
        _ statement: borrowing Bool,
        guardReads: borrowing Set<String>,
    ) -> SelectedArm? {
        // Declare the names in one scope with the body.
        let selection = selection(of: subject, by: patterns)
        let used = namesTaken(byBodyOf: arm, from: patterns[0], guardReads: guardReads)
        names.enterBlock()
        defer {
            names.leaveBlock()
        }
        let held = selection.subject
        let declared = declareNames(of: patterns, using: used) { name in
            holder.declare(name.name, forPartOf: held, holding: name.type, at: name.range)
        }
        let unused = localsHolding(patterns[0].bindings.filter { !used.contains($0.name) }, of: held)
        guard let locals = declared?.merging(unused, uniquingKeysWith: { used, _ in used }),
              let taken = take(patterns, as: locals, from: selection) else {
            return nil
        }

        // Check the body, after whatever every pattern does alike.
        guard var branch = body(arm.body, asStatement: statement) else {
            return nil
        }
        branch.statements = taken.shared + branch.statements
        return SelectedArm(
            owner: taken.owner,
            names: taken.names,
            branch: branch,
            keepsSubject: selection.keepsWhole,
        )
    }

    /// How an arm with `patterns` takes `subject`. Its names own their parts of a value that the match owns, unless one
    /// of the patterns goes through a type whose `deinit` needs the whole value on the way to a part it names.
    private func selection(of subject: borrowing Subject, by patterns: borrowing [Pattern]) -> Selection {
        // Names for parts of a borrowed subject take nothing out of it.
        var held = subject.held
        guard held.partUse == .move, let type = typeKeeping(subject, whole: patterns) else {
            return Selection(subject: held, source: subject.source, keepsWhole: false)
        }

        // Name the parts where they lie, inside the whole value.
        held.partUse = .borrow
        held.keeper = .deinitOf(type)
        return Selection(subject: held, source: subject.source, keepsWhole: true)
    }

    /// The type whose `deinit` needs `subject`, a value that the match owns, whole while the names of `patterns` are
    /// used: the first on the way to a part that one of them names. Nil where there is none.
    private func typeKeeping(
        _ subject: borrowing Subject,
        whole patterns: borrowing [Pattern],
    ) -> StructID? {
        // Most programs declare no `deinit`.
        let (types, type) = (declarations.types.table, subject.held.type)
        guard types.declareDeinits else {
            return nil
        }

        // The `deinit` that is running keeps nothing whole for its own sake.
        let owner: LocalKind = if case .selfOfDeinit = subject.source {
            .deinitSelf
        } else {
            .let
        }

        // Ask about each name as about a move of its part.
        for name in patterns.flatMap(\.bindings) {
            let entered = types.enteredTypes(by: name.place.steps, from: type)
            let source = MoveSource(holder: .local(owner), enteredTypes: entered, among: types)
            if case .partOfDestroyed(let keeping) = source.position {
                return keeping
            }
        }
        return nil
    }

    /// The names that `pattern` gives to the body of `arm`: each but those that only the guard uses, which it bound in
    /// its own scope. `guardReads` holds the names that the guard reads.
    private func namesTaken(
        byBodyOf arm: borrowing WhenExpr.Arm,
        from pattern: borrowing Pattern,
        guardReads: borrowing Set<String>,
    ) -> Set<String> {
        // Every name is the body's where the guard reads none, which leaves the body unread here.
        let bound = Set(pattern.bindings.map(\.name))
        let inGuard = bound.intersection(copy guardReads)
        guard !inGuard.isEmpty else {
            return bound
        }

        // Leave out what the guard reads and the body doesn't use.
        let uses = BranchUses(of: arm.body)
        let usedByBody = uses.readOrCalled.union(uses.assigned.map(\.name))
        return bound.subtracting(inGuard.subtracting(usedByBody))
    }

    /// A hidden local for each of `parts`, by its name, whose value has something to destroy. The body reads none of
    /// those names, but each still owns its part of `subject`, which is destroyed only as the arm ends.
    private func localsHolding(
        _ parts: borrowing [Binding],
        of subject: borrowing HeldSubject,
    ) -> [String: LocalID] {
        // A name for a part of a borrowed subject owns nothing.
        guard subject.partUse == .move else {
            return [:]
        }

        // Any other part ends unseen.
        let owned = (copy parts).filter { declarations.types.table.needsDestroying($0.type) }
        return Dictionary(uniqueKeysWithValues: owned.map { part in
            (part.name, names.addHidden(part.type, kind: .let, at: part.range))
        })
    }

    /// What an arm takes as `selection` says into `locals`, those of the names of `patterns`. Returns nil where a
    /// consumed subject failed to be held.
    private func take(
        _ patterns: borrowing [Pattern],
        as locals: borrowing [String: LocalID],
        from selection: borrowing Selection,
    ) -> Taking? {
        // Take each part from where the subject holds it.
        let use = selection.subject.partUse.placeUse
        let move: CheckedExpr
        switch selection.source {
        case .held:
            return Taking(names: patterns.map { bindings(of: $0, to: locals, by: use) })
        case .selfOfDeinit(let place):
            return Taking(names: patterns.map { bindings(of: $0, to: locals, by: use, from: place.root) })
        case .moved(let moved):
            move = moved
        }

        // An arm that uses no part still takes a consumed subject, and destroys it unless it keeps it.
        guard !locals.isEmpty || selection.keepsWhole else {
            return Taking(names: patterns.map { _ in [] }, shared: [.expression(move)])
        }

        // The tests only read a consumed subject, so move it into a local of the arm's, where the names find their
        // parts.
        guard let owner = holder.held(move, kind: .let) else {
            return nil
        }
        let names = patterns.map { bindings(of: $0, to: locals, by: use, from: owner.place.root) }
        return Taking(owner: owner.declaration, names: names)
    }

    /// Has `declare` declare every name that `patterns` give, and returns the locals of those `used`, or nil where one
    /// can't be declared.
    private func declareNames(
        of patterns: borrowing [Pattern],
        using used: borrowing Set<String>,
        declare: (borrowing Binding) -> LocalID?,
    ) -> [String: LocalID]? {
        // The patterns give the same names, so the first stands for them all.
        var locals: [String: LocalID] = [:]
        for part in patterns[0].bindings {
            guard let local = declare(part) else {
                return nil
            }
            if used.contains(part.name) {
                locals[part.name] = local
            }
        }
        return locals
    }

    /// The statements that give `locals` the parts that `pattern` names, each taken by `use`, from the subject or,
    /// where `root` says so, from the same parts of what lies there.
    private func bindings(
        of pattern: borrowing Pattern,
        to locals: borrowing [String: LocalID],
        by use: borrowing PlaceUse,
        from root: borrowing CheckedPlaceRoot? = nil,
    ) -> [CheckedStmt] {
        var statements: [CheckedStmt] = []
        for part in pattern.bindings {
            guard let local = locals[part.name] else {
                continue
            }
            let place = CheckedPlace(root: copy root ?? part.place.root, steps: part.place.steps)
            let value = CheckedExpr(kind: .place(place, copy use), type: part.type, range: part.range)
            statements.append(.binding(local, at: part.range, value))
        }
        return statements
    }

    private func body(_ block: borrowing Block, asStatement: borrowing Bool) -> BranchedValue.Branch? {
        // A statement's arm gives no value.
        if copy asStatement {
            let statements = BodyChecker(expressions: expressions).check(copy block)
            return BranchedValue.Branch(statements: consume statements, end: .void(at: block.closingBrace))
        }

        // An arm of a match used for its value ends in one as an `if`'s branch does.
        return BranchChecker(expressions: expressions).branch(copy block)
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
