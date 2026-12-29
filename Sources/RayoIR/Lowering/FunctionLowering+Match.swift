import RayoCheckedModule
import RayoSource

/// Lowers a match, as steps that each try some of its arms on the subject. Consecutive arms whose patterns only name
/// cases make one step, a switch on the subject's tag. Any other arm is a step of its own, which tests each pattern.
extension FunctionLowering {
    /// Lowers `match`, computing the value of the arm that runs into `destination` as `compute(_:into:)` does.
    mutating func lowerMatch(_ match: borrowing CheckedMatch, into destination: consuming Destination?) {
        // Hold the subject while the arms are tried. A temporary that it borrows is kept until the arm ends.
        openScope(.block)
        let arms = match.arms.map { MatchArm($0) }
        let range = match.value.range
        declare(match.subject, at: range, givenBy: match.value)
        let subject = subject(heldBy: match.subject, at: range, testedBy: arms)

        // Try the arms in order, each step where those before it take no value.
        let exit = MatchExit(destination: destination, join: builder.newBlock())
        var remaining = arms[...]
        while !remaining.isEmpty {
            let step = remaining.prefix(armsOfNextStep(of: remaining))
            remaining = remaining.dropFirst(step.count)
            lowerStep(step, isLast: remaining.isEmpty, on: subject, to: exit)
        }

        // Go on after the match, where every arm that runs to its end leads.
        builder.resume(in: exit.join)
        closeScope()
    }

    /// The subject that `local` holds, which the source writes at `range`, with its tag read where `arms` test it.
    private mutating func subject(
        heldBy local: consuming LocalID,
        at range: consuming SourceLocation,
        testedBy arms: borrowing [MatchArm],
    ) -> MatchSubject {
        // A match that always runs the same code tests nothing, so read the subject, which must hold a value.
        let isReference = builder.isReference(local)
        let place = Place(root: isReference ? .referent(of: local) : .local(local))
        let owner = isReference ? nil : copy local
        guard arms.count > 1 || arms[0].rows.count > 1 else {
            builder.emit(keepingAlive(place, at: copy range))
            return MatchSubject(place: place, owner: owner, range: range, tag: nil)
        }

        // Read the tag before the first pattern, for every pattern that names a case of the subject.
        guard case .enumCase(_, let type, _, let patternRange)? = arms[0].rows[0].patterns.first else {
            preconditionFailure("a match that tests its subject tests its case first")
        }
        let tag = readTag(of: place, as: type, at: patternRange)
        return MatchSubject(place: place, owner: owner, range: range, tag: tag)
    }

    /// Reads the tag, a `type`, of the enum in `place` for a pattern that the source writes at `range`.
    private mutating func readTag(
        of place: borrowing Place,
        as type: consuming ScalarType,
        at range: consuming SourceLocation,
    ) -> MatchSelector {
        let read = Operand.read(place.appending(.discriminant), at: copy range)
        return MatchSelector(value: readNow(read, of: .scalar(copy type), at: copy range), type: type, range: range)
    }

    /// How many of `arms`, those left to try, the next step tries.
    private func armsOfNextStep(of arms: borrowing ArraySlice<MatchArm>) -> Int {
        // Take arms for as long as the tag alone selects them.
        var count = 0
        var seen: Set<Int128> = []
        for (index, arm) in zip(arms.indices, copy arms) {
            // A guard, or a pattern that tests more, needs a step of its own. The last row of the last arm takes every
            // value left, so it tests nothing.
            let isLast = index == arms.endIndex - 1
            let tags = arm.rows.dropLast(isLast ? 1 : 0).map(\.tags)
            guard arm.condition == nil, !tags.contains(nil) else {
                break
            }

            // So does an arm whose cases the ones before it took, since the switch would have no edge to it.
            let countBefore = seen.count
            seen.formUnion(tags.flatMap { $0 ?? [] })
            guard isLast || seen.count > countBefore else {
                break
            }
            count += 1
        }

        // An arm that needs a step of its own has it once it comes first.
        return max(count, 1)
    }

    /// Lowers a step that tries `arms` on `subject`, and goes on in the block that a value none of them takes reaches.
    /// Where `isLast` says that they end the match, there is none, since the last row takes every value left.
    private mutating func lowerStep(
        _ arms: borrowing ArraySlice<MatchArm>,
        isLast: consuming Bool,
        on subject: borrowing MatchSubject,
        to exit: borrowing MatchExit,
    ) {
        // Make a block for each row, and a place to note which row a guarded arm was selected by.
        let entries = arms.map { arm in
            arm.rows.map { _ in builder.newBlock() }
        }
        let choices = arms.map { $0.usesRowAfterGuard ? builder.newTemporary(.uint) : nil }

        // Go on to the block of the row that takes the value.
        var targets = Array(zip(arms.flatMap(\.rows), entries.flatMap(\.self)))
        let failed = isLast ? targets.removeLast().1 : builder.newBlock()
        dispatch(on: subject, among: targets, otherwise: failed)

        // Run each arm from its rows' blocks.
        for ((arm, entries), choice) in zip(zip(copy arms, entries), choices) {
            enter(arm, from: entries, noting: choice, otherwise: failed, on: subject)
            lowerBody(of: arm, on: subject, into: exit.destination)
            builder.end(with: .goto(exit.join))
        }

        // Go on with the values that no arm took.
        if !isLast {
            builder.resume(in: failed)
        }
    }

    /// Lowers the body of `arm`, computing its value into `destination` as `compute(_:into:)` does. The names that the
    /// arm's row gave the body end after it, and so does the value of `subject` where the arm keeps it.
    private mutating func lowerBody(
        of arm: borrowing MatchArm,
        on subject: borrowing MatchSubject,
        into destination: consuming Destination?,
    ) {
        // Every row gives the same names, so the first stands for them all.
        openScope(.block)
        if arm.keepsSubject, let owner = owner(of: arm.rows[0], from: subject) {
            own(owner, at: subject.range)
        }
        for case .binding(let local, let range, _) in arm.rows[0].bodyNames {
            own(local, at: range)
        }

        // Lower the body.
        lower(arm.body, into: destination)
        closeScope()
    }

    /// Goes on from `entries`, the blocks of the rows of `arm`, in one block where the arm's body can run. That
    /// declares the names that the row gives, and asks the guard, which goes on to `failed` where it doesn't hold. A
    /// subject that the match owns ends as the body's names take their parts of it. `choice` holds the row's index
    /// while the guard runs, where the body's names depend on it.
    private mutating func enter(
        _ arm: borrowing MatchArm,
        from entries: borrowing [BlockID],
        noting choice: consuming LocalID?,
        otherwise failed: borrowing BlockID,
        on subject: borrowing MatchSubject,
    ) {
        // Without a guard, the row alone selects the arm.
        guard let condition = arm.condition else {
            inEach(of: entries, reaching: arm.rows) { $0.takeParts(for: $1, of: arm, from: subject) }
            return
        }

        // Ask the guard with the names it reads.
        if let choice {
            note(entries, in: choice, at: subject.range)
        }
        inEach(of: entries, reaching: arm.rows) { $0.declare($1.guardNames) }
        let holds = value(ofGuard: condition, on: subject)
        let selected = builder.newBlock()
        builder.end(with: .branch(holds, then: selected, otherwise: copy failed))
        builder.resume(in: selected)

        // Declare the body's names, which go by the row where there are several.
        guard let choice else {
            takeParts(for: arm.rows[0], of: arm, from: subject)
            return
        }
        let blocks = arm.rows.map { _ in builder.newBlock() }
        let targets = blocks.dropLast().enumerated().map { SwitchTarget(value: Int128($0), block: $1) }
        let row = Operand.read(Place(root: .local(choice)), at: subject.range)
        select(
            on: MatchSelector(value: row, type: .uint, range: subject.range),
            among: targets,
            otherwise: blocks[blocks.count - 1],
        )
        inEach(of: blocks, reaching: arm.rows) { $0.takeParts(for: $1, of: arm, from: subject) }
    }

    /// Stores in `choice`, at the start of each of `entries`, the index of the row that the block belongs to.
    private mutating func note(
        _ entries: borrowing [BlockID],
        in choice: consuming LocalID,
        at range: borrowing SourceLocation,
    ) {
        for (index, entry) in entries.enumerated() {
            builder.resume(in: entry)
            let destination = Destination(Place(root: .local(choice)), at: copy range)
            builder.emit(.operand(.constant(.integer(Int128(index), .uint))), into: destination, range: copy range)
        }
    }

    /// Has `declare` declare names of each of `rows` in the block that the row reaches, one of `blocks`, and goes on in
    /// one block after them all.
    private mutating func inEach(
        of blocks: borrowing [BlockID],
        reaching rows: borrowing [MatchArm.Row],
        _ declare: (inout FunctionLowering, MatchArm.Row) -> Void,
    ) {
        // A single row goes on in its own block.
        guard blocks.count > 1 else {
            builder.resume(in: blocks[0])
            declare(&self, rows[0])
            return
        }

        // Several meet in a new one.
        let shared = builder.newBlock()
        for (row, block) in zip(copy rows, copy blocks) {
            builder.resume(in: block)
            declare(&self, row)
            builder.end(with: .goto(shared))
        }
        builder.resume(in: shared)
    }

    /// Declares `names`, each of which refers to a part of a match's subject or takes it.
    private mutating func declare(_ names: borrowing [CheckedStmt]) {
        for case .binding(let local, let range, let value) in copy names {
            declare(local, at: range, givenBy: value)
        }
    }

    /// Declares the names that `row` gives the body of `arm`, and destroys the parts that none of them takes of a value
    /// that the match owns, unless the arm keeps the value.
    private mutating func takeParts(
        for row: borrowing MatchArm.Row,
        of arm: borrowing MatchArm,
        from subject: borrowing MatchSubject,
    ) {
        // Take a consumed subject, and give each name its part.
        declare(row.owner.map { [$0] } ?? [])
        declare(row.bodyNames)

        // Destroy what is left, where there is something to destroy in the value.
        if !arm.keepsSubject, let owner = owner(of: row, from: subject),
           types.needsDestroying(builder.local(owner).type) {
            destroy(owner, at: subject.range)
        }
    }

    /// The hidden local that holds the value that the match owns once `row` is selected: the one that the row moves a
    /// consumed subject into, or the one that holds `subject` itself. Nil where the match owns none.
    private func owner(
        of row: borrowing MatchArm.Row,
        from subject: borrowing MatchSubject,
    ) -> LocalID? {
        if case .binding(let owner, _, _)? = row.owner {
            owner
        } else {
            subject.owner
        }
    }

    /// The value of the guard `condition`, which must leave `subject` as it is on every path out of it.
    private mutating func value(
        ofGuard condition: borrowing CheckedExpr,
        on subject: borrowing MatchSubject,
    ) -> Operand {
        // A jump out of the guard ends a subject that the match owns.
        openScope(.block)
        if let owner = subject.owner {
            own(owner, at: subject.range)
        }

        // Use the subject after the guard, so nothing in the guard may change it, and a jump out of it neither.
        openScope(.statement)
        hold(.place(subject.place, at: subject.range))
        let holds = readNow(operand(of: condition), of: .bool, at: condition.range)
        closeScope()

        // The guard leaves the subject to the arms.
        scopes.removeLast()
        return holds
    }

    /// Ends the current block by going on to the block of the first of `rows` that takes the value of `subject`, or to
    /// `failed` where none does.
    private mutating func dispatch(
        on subject: borrowing MatchSubject,
        among rows: borrowing [(row: MatchArm.Row, block: BlockID)],
        otherwise failed: borrowing BlockID,
    ) {
        // Rows that only name cases select by the tag. Each tag goes to the first row that has it.
        let tags = rows.compactMap(\.row.tags)
        if tags.count == rows.count {
            var seen: Set<Int128> = []
            let targets = zip(tags, copy rows).flatMap { tags, row in
                tags.filter { seen.insert($0).inserted }.map { SwitchTarget(value: $0, block: row.block) }
            }
            select(on: subject.tag, among: targets, otherwise: failed)
            return
        }

        // Test any others one after another.
        for (index, (row, block)) in rows.enumerated() {
            let isLast = index == rows.count - 1
            let next = isLast ? copy failed : builder.newBlock()
            test(row.patterns, on: subject, goingTo: block, otherwise: next)
            if !isLast {
                builder.resume(in: next)
            }
        }
    }

    /// Ends the current block by going on to the block of the one of `targets` whose value `selector` has, or to
    /// `otherwise`. A single target takes a comparison, and several a switch.
    private mutating func select(
        on selector: borrowing MatchSelector?,
        among targets: consuming [SwitchTarget],
        otherwise: borrowing BlockID,
    ) {
        // Without a target, every value goes on.
        guard let selector = copy selector, let first = targets.first else {
            builder.end(with: .goto(copy otherwise))
            return
        }

        // Compare with the only one, or switch among them.
        if targets.count == 1 {
            let only = Constant.integer(first.value, selector.type)
            compare(selector.value, with: only, at: selector.range, failingTo: otherwise)
            builder.end(with: .goto(first.block))
        } else {
            builder.end(with: .switchInt(selector.value, cases: targets, otherwise: copy otherwise))
        }
    }

    /// Ends the current block by going on to `taken` where one of `patterns` takes the value of `subject`, and to
    /// `failed` where none does.
    private mutating func test(
        _ patterns: borrowing [CheckedPattern],
        on subject: borrowing MatchSubject,
        goingTo taken: borrowing BlockID,
        otherwise failed: borrowing BlockID,
    ) {
        for (index, pattern) in patterns.enumerated() {
            // A pattern that doesn't take the value leaves it to the next.
            let isLast = index == patterns.count - 1
            let next = isLast ? copy failed : builder.newBlock()
            test(pattern, at: subject.place, tag: subject.tag, failingTo: next)
            builder.end(with: .goto(copy taken))
            if !isLast {
                builder.resume(in: next)
            }
        }
    }

    /// Tests that `pattern` takes the value in `place`, whose tag is `tag` where it was read already. Goes on in a
    /// block where it does, and to `failed` as soon as a part of it doesn't.
    private mutating func test(
        _ pattern: borrowing CheckedPattern,
        at place: consuming Place,
        tag: consuming MatchSelector?,
        failingTo failed: borrowing BlockID,
    ) {
        switch pattern {
        // A name or `_` takes every value.
        case .any:
            break

        // A literal takes the value it is equal to.
        case .integer(let value, let type, let range):
            compare(.read(place, at: range), with: .integer(value, type), at: range, failingTo: failed)
        case .bool(let value, let range):
            compare(.read(place, at: range), with: .bool(value), at: range, failingTo: failed)

        // A case takes its own values, once its payload's patterns take theirs, which lie there only in that case.
        case .enumCase(let variant, let type, let payload, let range):
            let tag = tag ?? readTag(of: place, as: type, at: range)
            compare(tag.value, with: .integer(Int128(variant.index), type), at: range, failingTo: failed)
            for (index, part) in payload.enumerated() {
                test(part, at: place.appending(.payload(variant, index)), tag: nil, failingTo: failed)
            }
        }
    }

    /// Compares `value` with `expected` for a pattern that the source writes at `range`. Goes on in a new block where
    /// they are equal, and to `failed` where they aren't.
    private mutating func compare(
        _ value: consuming Operand,
        with expected: consuming Constant,
        at range: borrowing SourceLocation,
        failingTo failed: borrowing BlockID,
    ) {
        // Compute whether they are equal.
        let result = Place(root: .local(builder.newTemporary(.bool)))
        let test = Rvalue.binary(.comparison(.equal), value, .constant(expected))
        builder.emit(test, into: Destination(result, at: copy range), range: copy range)

        // Go on by that.
        let equal = builder.newBlock()
        builder.end(with: .branch(.read(result, at: copy range), then: equal, otherwise: copy failed))
        builder.resume(in: equal)
    }
}

/// What every arm of a match does with its value, and where it goes on.
private struct MatchExit {
    /// Where the arm computes its value, or nil where the value is dropped.
    let destination: Destination?
    /// The block after the match.
    let join: BlockID
}

/// The subject of a match while its arms are tried.
private struct MatchSubject {
    let place: Place
    /// The hidden local that holds the subject's value, or nil where the match refers to a place that something else
    /// owns.
    let owner: LocalID?
    /// Where the source writes the subject.
    let range: SourceLocation
    /// The subject's tag, read once for every test, or nil where the match tests nothing.
    let tag: MatchSelector?
}

/// An integer that selects among blocks: an enum's tag, or the index of a row.
private struct MatchSelector {
    let value: Operand
    let type: ScalarType
    let range: SourceLocation
}
