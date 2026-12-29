import RayoCheckedModule
import RayoSyntax

/// Finds what the runs on other platforms do at a `static if` with the locals in scope there. A value that one of them
/// reads counts as used, so a program isn't refused on one platform for a value that it needs on another.
struct OtherTargetRunsFinder {
    /// What lies where the way to a place leaves the local it starts from.
    private enum WayEnd {
        /// The place itself.
        case place
        /// A pointer, which leads on to memory that no local holds.
        case pointer
        /// A value with no such part, as a method is none.
        case value
    }

    let expressions: ExpressionChecker

    private var names: NameScopes { expressions.names }
    private var types: NamedTypes { expressions.module.declarations.types }

    /// What the runs on the other platforms do at `staticIf`, where `taken` is the branch that the target takes, or nil
    /// where it takes none, and `untaken` are the others. Gives nil where those runs do as the target's does and need
    /// no local's value there.
    func runs(at staticIf: StaticIf<Block>, taken: Block?, untaken: [Block]) -> OtherTargetRuns? {
        // Find the locals that some branch reads, whether or not a platform takes it, and those whose values go on.
        let read = untaken.flatMap { localsRead(in: $0) }
        let keeping = OtherTargetReads(expressions: expressions)
        let kept = taken.map { keeping.localsKept(assignedBy: $0, in: staticIf) } ?? []
        let readLocals = kept.union(read).sorted()

        // Follow a run on each other platform through the branch that it takes, or past them all.
        let runs = expressions.module.target.branchesOfOtherPlatforms(in: staticIf).map { other in
            other.map { other in other.branch.map { steps(of: NameUses(of: $0, on: other.target)) } ?? [] }
        }
        guard !readLocals.isEmpty || runs.contains(where: { $0 != nil }) else {
            return nil
        }
        return OtherTargetRuns(reading: readLocals, taking: runs)
    }

    /// The locals that some run through `branch` may read, whole or in part.
    private func localsRead(in branch: borrowing Block) -> Set<LocalID> {
        var locals: Set<LocalID> = []
        RunStep.forEachUse(in: steps(of: NameUses(of: branch))) { step in
            if case .read(let place, _) = step {
                locals.insert(place.local)
            }
        }
        return locals
    }

    /// The steps of `uses`, with the place in a local that each name leads to.
    private func steps(of uses: borrowing NameUses) -> [RunStep<LocalPlace>] {
        uses.steps.compactMap(resolved)
    }

    /// `step` with the place in a local that each name leads to, or nil for a use of a place that lies in no local.
    private func resolved(_ step: RunStep<NamedPlace>) -> RunStep<LocalPlace>? {
        switch step {
        // Finding a place reads only a pointer on the way to it.
        case .read(let place, let range):
            found(place).flatMap { place.isOnlyFound && $0.end != .pointer ? nil : .read($0.part, at: range) }
        // An assignment through a pointer changes no local, and reads the one that holds the pointer.
        case .assign(let place, let range):
            found(place).map { $0.end == .place ? .assign($0.part, at: range) : .read($0.part, at: range) }
        case .choice(let ways):
            .choice(ways.map { $0.compactMap(resolved) })
        case .loop(let test, let alwaysHolds, let body):
            .loop(test: test.compactMap(resolved), alwaysHolds: alwaysHolds, body: body.compactMap(resolved))
        case .jump(let jump):
            .jump(jump)
        }
    }

    /// The part of a local that `place` names, as far as its value has the parts that the place leads through, and
    /// what lies there; or nil where the name stands for no local.
    private func found(_ place: NamedPlace) -> (part: LocalPlace, end: WayEnd)? {
        // Go on from what the name stands for.
        guard let start = names.localPart(namedBy: place.name, for: place.use) else {
            return nil
        }
        let parts = start.fields.map(NamedPlace.Part.field) + place.parts

        // Step into each part, while the value there has it.
        var type = names[start.local].type
        var steps: [LocalPlace.Step] = []
        for part in parts {
            guard let next = step(into: part, of: type) else {
                break
            }
            steps.append(next.step)
            type = next.type
        }
        let end: WayEnd = if steps.count == parts.count {
            .place
        } else if case .pointer = type {
            .pointer
        } else {
            .value
        }
        return (LocalPlace(of: start.local, at: steps), end)
    }

    /// The step into `part` of a value of `type`, and the part's type, or nil where the value has no such part.
    private func step(
        into part: NamedPlace.Part,
        of type: RayoType,
    ) -> (step: LocalPlace.Step, type: RayoType)? {
        switch part {
        case .field(let name):
            guard let structure = types.structure(type), let index = structure.fieldIndex(named: name) else {
                return nil
            }
            return (.field(index), structure.fields[index].type)
        case .element(let index):
            guard case .array(let count, let element) = type else {
                return nil
            }
            return (.element(index.flatMap { $0 < count ? $0 : nil }), element)
        }
    }
}
