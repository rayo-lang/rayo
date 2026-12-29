import RayoCheckedModule
import RayoSyntax

/// Finds the locals in scope at a `static if` whose values a run on another platform may read, though the branch the
/// target takes doesn't. A value that a local holds there counts as used, so a program isn't refused on one platform
/// for a value that it needs on another.
struct OtherTargetReads {
    /// What a branch assigns, by the parts of locals that its places stand for.
    private struct Assignments {
        /// The parts it assigns, on some run through it, each with how many assignments stand before its first.
        var assigned: [(part: LocalPart, order: Int)] = []
        /// The parts it assigns whole on every run that doesn't leave it first.
        var overwritten: [(part: LocalPart, overwrite: BranchUses.Overwrite)] = []
    }

    let expressions: ExpressionChecker

    private var names: NameScopes { expressions.names }
    private var types: NamedTypes { expressions.module.declarations.types }

    /// The locals that other platforms read at `staticIf`, in the order the body declares them, where `taken` is the
    /// branch the target takes, or nil where it takes none, and `untaken` are the others.
    func locals(at staticIf: StaticIf<Block>, taken: Block?, untaken: [Block]) -> [LocalID] {
        let kept = taken.map { localsKept(assignedBy: $0, in: staticIf) } ?? []
        return localsRead(by: untaken).union(kept).sorted()
    }

    /// The locals that `untaken`, the branches the target doesn't take, may read.
    private func localsRead(by untaken: [Block]) -> Set<LocalID> {
        untaken.reduce(into: []) { locals, branch in
            let uses = BranchUses(of: branch)
            let read = uses.read.compactMap { names.localPart(namedBy: $0, for: .ordinary) }
            let called = uses.called.compactMap { names.localPart(namedBy: $0, for: .call) }
            locals.formUnion((read + called).map(\.local))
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
            overwritten: uses.overwritten.compactMap { place, overwrite in
                localPart(at: place).map { ($0, overwrite) }
            },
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

    /// Whether every run of the branch that makes `assignments` ends the value that `part`, or an element of it where
    /// `isWhole` is false, holds before the branch, with no code to read it.
    private func isReplaced(_ part: LocalPart, assignedWhole isWhole: Bool, by assignments: Assignments) -> Bool {
        // Find the first assignment that destroys the value where a `deinit` may read it.
        let firstRead = assignments.assigned
            .filter { $0.part.contains(part) && deinitMayRead(part, assignedWhole: isWhole, inDestroying: $0.part) }
            .map(\.order)
            .min() ?? .max

        // An assignment before that one replaces the value, but on a run that leaves first and keeps it.
        return assignments.overwritten.contains { other in
            other.part.contains(part) && other.overwrite.order < firstRead
                && !other.overwrite.exits.contains { mayBeRead(part, assignedWhole: isWhole, after: $0) }
        }
    }

    /// Whether code that runs after a run leaves by `exit` may read what `part`, or an element of it where `isWhole`
    /// is false, holds then.
    private func mayBeRead(_ part: LocalPart, assignedWhole isWhole: Bool, after exit: BranchUses.Exit) -> Bool {
        // A pass leaves the locals declared before its loop to the next pass and to the code after the loop.
        if exit == .pass, let declaredBefore = expressions.jumps.localsBeforeLoop, part.local.index < declaredBefore {
            return true
        }

        // Any other local ends at the exit, and what it holds with it, but what it only names lives on.
        return !names[part.local].kind.ownsValue
            || deinitMayRead(part, assignedWhole: isWhole, inDestroying: LocalPart(local: part.local))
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
        var entered = [names[part.local].type]
        for field in part.fields {
            guard let structure = types.structure(entered[entered.count - 1]),
                  let index = structure.fieldIndex(named: field) else {
                break
            }
            entered.append(structure.fields[index].type)
        }
        return entered
    }
}
