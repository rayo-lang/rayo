import RayoCheckedModule
import RayoIR

/// Which accesses are live at a point of a body: those that later code uses, those that they depend on, and those that
/// the values it reads depend on.
///
/// The tracker moves from one point to another by what differs between the two, so the accesses that stay live on the
/// way add nothing to the cost.
struct LiveAccessTracker: ~Copyable {
    /// The accesses live at the point.
    private(set) var accesses: AccessSet
    /// What code after the point uses.
    private(set) var uses: LaterUses
    /// What the values at the point depend on.
    private var dependencies: DependencyState

    /// How many of the uses keep each access live, indexed by `AccessID`.
    private var useCounts: [Int]
    /// Whether some statement makes a value in each local depend on an access, indexed by `LocalID`. A read of any
    /// other local keeps no access live.
    private let holdsDependentValue: [Bool]

    /// Starts at a point of `body` that no code follows, and where no value depends on an access.
    init(_ body: borrowing IRBody, accessCount: borrowing Int) {
        accesses = AccessSet(count: accessCount)
        uses = LaterUses(accesses: accesses, readReferences: LocalSet(count: body.locals.count))
        dependencies = DependencyState(entering: body, accessCount: accessCount)
        useCounts = Array(repeating: 0, count: accessCount)
        holdsDependentValue = Self.localsHoldingDependentValues(in: body)
    }

    /// Whether some statement of `body` makes a value in each of its locals depend on an access, indexed by `LocalID`.
    private static func localsHoldingDependentValues(in body: borrowing IRBody) -> [Bool] {
        var holds = Array(repeating: false, count: body.locals.count)
        for block in body.blocks {
            for case .depend(let place, _) in block.statements {
                if let local = place.local {
                    holds[local.index] = true
                }
            }
        }
        return holds
    }

    /// Moves to a point where later code uses what `usesDiffer` says it doesn't use here, and the other way round, and
    /// where values depend on what `newDependencies` holds. Adds to `changed` the accesses live at only one of the two
    /// points.
    ///
    /// The uses that start are counted before those that stop, since many moves only change what keeps an access live.
    mutating func move(
        whereUsesDiffer usesDiffer: borrowing LaterUses.Difference,
        dependingOn newDependencies: borrowing DependencyState,
        noting changed: inout [AccessID],
    ) {
        // Take in what values depend on there, for the uses of here.
        let dependents = dependencies.dependents(differingFrom: newDependencies)
        for access in dependents.accesses where uses.accesses.contains(access) {
            add(newDependencies.dependencies(of: access), noting: &changed)
            remove(dependencies.dependencies(of: access), noting: &changed)
        }
        for local in dependents.locals where uses.readReferences.contains(local) {
            add(newDependencies.dependencies(of: local), noting: &changed)
            remove(dependencies.dependencies(of: local), noting: &changed)
        }
        dependencies = copy newDependencies

        // Add the uses that only the code after that point makes.
        for access in usesDiffer.accesses where uses.accesses.toggle(access) {
            add([access], noting: &changed)
            add(dependencies.dependencies(of: access), noting: &changed)
        }
        for local in usesDiffer.readReferences where uses.readReferences.toggle(local) {
            add(dependencies(ofReference: local), noting: &changed)
        }

        // Remove those that only the code after this point makes.
        for access in usesDiffer.accesses where !uses.accesses.contains(access) {
            remove([access], noting: &changed)
            remove(dependencies.dependencies(of: access), noting: &changed)
        }
        for local in usesDiffer.readReferences where !uses.readReferences.contains(local) {
            remove(dependencies(ofReference: local), noting: &changed)
        }
    }

    /// The accesses that the value of the reference `local` depends on.
    private func dependencies(ofReference local: borrowing LocalID) -> Set<AccessID> {
        holdsDependentValue[local.index] ? dependencies.dependencies(of: local) : []
    }

    /// Counts one use more that keeps each of `kept` live, and adds to `changed` those that no other did.
    private mutating func add(_ kept: consuming some Sequence<AccessID>, noting changed: inout [AccessID]) {
        for access in kept {
            useCounts[access.index] += 1
            if useCounts[access.index] == 1 {
                accesses.insert(access)
                changed.append(access)
            }
        }
    }

    /// Counts one use less that keeps each of `kept` live, and adds to `changed` those that no other does.
    private mutating func remove(_ kept: consuming some Sequence<AccessID>, noting changed: inout [AccessID]) {
        for access in kept {
            useCounts[access.index] -= 1
            if useCounts[access.index] == 0 {
                accesses.remove(access)
                changed.append(access)
            }
        }
    }
}

/// What the code after a point uses: the accesses it uses, and the references it reads, whose values alone depend on
/// accesses.
struct LaterUses: Equatable {
    /// What the code after only one of two points uses.
    struct Difference {
        var accesses: [AccessID] = []
        var readReferences: [LocalID] = []
    }

    var accesses: AccessSet
    var readReferences: LocalSet

    /// What only one of these uses and `other` holds.
    func difference(from other: borrowing LaterUses) -> Difference {
        // Most points differ in one set at most, and equal sets mostly share their bits, so it is quick to skip one.
        let isUsingSame = accesses == other.accesses
        let isReadingSame = readReferences == other.readReferences
        return Difference(
            accesses: isUsingSame ? [] : accesses.ids(differingFrom: other.accesses),
            readReferences: isReadingSame ? [] : readReferences.ids(differingFrom: other.readReferences)
        )
    }
}

extension LaterUses {
    init(_ state: borrowing AccessUseState) {
        self.init(accesses: state.accesses.ids, readReferences: state.values.readReferences)
    }
}
