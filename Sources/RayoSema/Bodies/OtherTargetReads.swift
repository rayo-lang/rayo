import RayoCheckedModule
import RayoSyntax

/// Finds the values of the locals in scope at a `static if` that a run on another platform may read, in its branch or
/// after it leaves early, though the branch the target takes doesn't. Such a value counts as used, so a program isn't
/// refused on one platform for a value that it needs on another.
struct OtherTargetReads {
    /// What a branch assigns, by the parts of locals that its places stand for, each with how many assignments stand
    /// before its first in the branch.
    private struct Assignments {
        /// The parts it assigns, on some run through it.
        var assigned: [(part: LocalPart, order: Int)] = []
        /// The parts it assigns whole on every run that comes to its end.
        var overwritten: [(part: LocalPart, order: Int)] = []
        /// Whether some run may come to its end.
        var reachesEnd = true
    }

    let expressions: ExpressionChecker

    private var names: NameScopes { expressions.names }
    private var types: NamedTypes { expressions.module.declarations.types }

    /// The marks of what other platforms read at `staticIf`, where `taken` is the branch the target takes, or nil where
    /// it takes none, and `untaken` are the others: the locals they read, in the order the body declares them, then
    /// each way that one of their runs leaves early.
    func marks(at staticIf: StaticIf<Block>, taken: Block?, untaken: [Block]) -> [CheckedStmt] {
        // Find the locals that the other branches read, and those whose values go on past them.
        let uses = untaken.map { BranchUses(of: $0) }
        let kept = taken.map { localsKept(assignedBy: $0, in: staticIf) } ?? []
        let locals = localsRead(by: uses).union(kept).sorted()

        // Mark them, where there are any, and each exit. A `break` or a `continue` outside every loop is a mistake on
        // the platform that compiles it, and leaves nothing.
        let reads = locals.isEmpty ? [] : [CheckedStmt.otherTargetReads(locals)]
        let exits = uses.flatMap(\.exits).filter { $0.scope == .function || expressions.jumps.localsBeforeLoop != nil }
        return reads + exits.map { .otherTargetExit(checked($0)) }
    }

    /// The locals that the branches of `untaken`, those the target doesn't take, may read.
    private func localsRead(by untaken: [BranchUses]) -> Set<LocalID> {
        untaken.reduce(into: []) { locals, uses in
            let read = uses.read.compactMap { names.localPart(namedBy: $0, for: .ordinary) }
            let called = uses.called.compactMap { names.localPart(namedBy: $0, for: .call) }
            locals.formUnion((read + called).map(\.local))
        }
    }

    /// `exit`, with the parts of locals that its assignments' places stand for, and the locals in scope whose values
    /// outlive it.
    private func checked(_ exit: BranchUses.Exit) -> OtherTargetExit {
        // Leave out a place that lies in no local, or in a field that its struct lacks.
        let overwritten = exit.overwritten.sorted { $0.value < $1.value }.compactMap { place, _ in
            localPart(at: place).flatMap { checked($0) }
        }
        let handedOn = names.localsInScope.filter { outlives(exit.scope, $0) }
        return OtherTargetExit(from: exit.scope, overwriting: overwritten, handingOn: handedOn)
    }

    /// `part`, with its fields found in their structs, or nil where a struct lacks one.
    private func checked(_ part: LocalPart) -> OtherTargetExit.Part? {
        let fields = fields(of: part)
        guard fields.count == part.fields.count else {
            return nil
        }
        return OtherTargetExit.Part(of: part.local, at: fields.map(\.index))
    }

    /// Whether code that runs after a run leaves `scope` may read a value that `local`, or the place it names, holds
    /// then.
    private func outlives(_ scope: OtherTargetExit.Scope, _ local: LocalID) -> Bool {
        // A local that names a place leaves the value there to whatever owns it. No code assigns through a shared
        // reference, so one leaves no value that the code before the exit gave the place.
        let kind = names[local].kind
        guard kind.ownsValue else {
            return !kind.holdsSharedReference
        }

        // A pass leaves the locals declared before its loop to the next pass and to the code after the loop.
        switch scope {
        case .function:
            return false
        case .pass:
            return local.index < expressions.jumps.localsBeforeLoop ?? 0
        }
    }

    /// The locals of which `taken`, the branch of `staticIf` the target takes, assigns a part whose value from before
    /// the `static if` some other platform's run may read: one that goes on past its branch, or the lack of one,
    /// with the value, or one whose branch destroys the value where a `deinit` reads it.
    private func localsKept(assignedBy taken: Block, in staticIf: StaticIf<Block>) -> Set<LocalID> {
        // Find what each other platform assigns, nothing where it takes no branch.
        let assignedElsewhere = expressions.module.target.branchesOfOtherPlatforms(in: staticIf).map { branch in
            branch.map { assignments(in: $0) } ?? Assignments()
        }

        // Keep the local of each part that one of them doesn't replace unread.
        return Set(BranchUses(of: taken).assigned.keys.compactMap { place in
            guard let part = localPart(at: place) else {
                return nil
            }
            let isUnread = assignedElsewhere.allSatisfy { isReplaced(part, assignedWhole: place.isWhole, by: $0) }
            return isUnread ? nil : part.local
        })
    }

    /// What `branch` assigns, leaving out each place that lies in no local.
    private func assignments(in branch: Block) -> Assignments {
        let uses = BranchUses(of: branch)
        return Assignments(
            assigned: uses.assigned.compactMap { place, order in localPart(at: place).map { ($0, order) } },
            overwritten: uses.overwritten.compactMap { place, order in localPart(at: place).map { ($0, order) } },
            reachesEnd: uses.reachesEnd,
        )
    }

    /// The part of a local that lies at `place`, or nil where the place lies in none.
    private func localPart(at place: AssignedPlace) -> LocalPart? {
        // Go on from what the name stands for to the field that the place leads to.
        guard var part = names.localPart(namedBy: place.name, for: .ordinary) else {
            return nil
        }
        part.fields += place.fields
        return part
    }

    /// Whether no run of the branch that makes `assignments` comes to its end with the value that `part`, or an element
    /// of it where `isWhole` is false, holds before the branch, or destroys that value where a `deinit` reads it.
    private func isReplaced(_ part: LocalPart, assignedWhole isWhole: Bool, by assignments: Assignments) -> Bool {
        // Find the first assignment that destroys the value where a `deinit` may read it.
        let firstRead = assignments.assigned
            .filter { $0.part.contains(part) && deinitMayRead(part, assignedWhole: isWhole, inDestroying: $0.part) }
            .map(\.order)
            .min()

        // Find the first assignment that replaces the value on every run. Where each run leaves the branch early, none
        // comes to the end with the value.
        let firstOverwrite = assignments.overwritten.filter { $0.part.contains(part) }.map(\.order).min()
        guard let replaced = firstOverwrite ?? (assignments.reachesEnd ? nil : .max) else {
            return false
        }
        return firstRead.map { replaced < $0 } ?? true
    }

    /// Whether destroying `holder`, which holds `part`, runs a `deinit` that may read the value of `part`, or of an
    /// element of it where `isWhole` is false. The `deinit` of the value itself is no use of it.
    private func deinitMayRead(_ part: LocalPart, assignedWhole isWhole: Bool, inDestroying holder: LocalPart) -> Bool {
        // Look at each value around the part, up to the holder.
        let entered = enteredTypes(by: part)
        if entered.dropFirst(holder.fields.count).dropLast().contains(where: { types.table.declaresDeinit($0) }) {
            return true
        }

        // An element's value may lie deeper, in a value that declares one.
        guard !isWhole, let type = entered.last else {
            return false
        }
        return types.table.needsDestroying(type)
    }

    /// The types of the values that the path to `part` leads through, the whole local's first and its own last. The
    /// path ends early at a field that its struct lacks.
    private func enteredTypes(by part: LocalPart) -> [RayoType] {
        [names[part.local].type] + fields(of: part).map(\.type)
    }

    /// The fields that the path to `part` leads through, each by its place in its struct's declaration, and its type.
    /// The path ends early at a field that its struct lacks.
    private func fields(of part: LocalPart) -> [(index: Int, type: RayoType)] {
        var fields: [(index: Int, type: RayoType)] = []
        var holder = names[part.local].type
        for name in part.fields {
            guard let structure = types.structure(holder), let index = structure.fieldIndex(named: name) else {
                break
            }
            holder = structure.fields[index].type
            fields.append((index, holder))
        }
        return fields
    }
}
