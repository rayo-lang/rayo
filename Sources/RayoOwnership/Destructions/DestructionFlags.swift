import RayoCheckedModule
import RayoIR
import RayoSource

/// The flags that say, as a function runs, whether a place holds a value, for each place that holds one on only some of
/// the paths to its destruction. A flag is false from where the place's local starts its life, true once a statement
/// gives the place a value, and false again once one takes the value.
struct DestructionFlags {
    /// A Bool temporary, and where the source writes what holds the value it speaks of.
    private struct Flag {
        let local: LocalID
        let range: SourceLocation

        /// The statements that start the flag's life with `value`.
        func starting(as value: consuming Bool) -> [Statement] {
            [.declare(local), set(to: .constant(.bool(value)))]
        }

        /// The statement that sets the flag to `value`.
        func set(to value: consuming Operand) -> Statement {
            set(by: .operand(value))
        }

        /// The statement that sets the flag to what `value` computes.
        func set(by value: consuming Rvalue) -> Statement {
            let destination = Destination(Place(root: .local(local)), at: range)
            return .compute(destination: destination, value: value, range: range)
        }
    }

    /// A value that a temporary took out of a place, before a store gave the place another.
    private struct Displacement {
        let place: Place
        /// What the place's local held just before.
        let state: LocalState
        let temporary: LocalID
    }

    /// A place that a reference may lead a move to.
    private struct Taking: Hashable {
        let reference: LocalID
        let place: Place
    }

    /// The flag of each place that has one.
    private var flags: [Place: Flag] = [:]
    /// The displacements that take a value out of a local's storage.
    private var displacements: [Displacement] = []
    /// The locals that the flags add to the body, after those it has.
    private var added: [IRLocal] = []

    /// The flag of `place`, a local of `body` or a part of one, which the source writes at `range`.
    mutating func flag(
        for place: borrowing Place,
        at range: borrowing SourceLocation,
        in body: borrowing IRBody,
    ) -> LocalID {
        if let flag = flags[copy place] {
            return flag.local
        }
        let local = newBool(in: body)
        flags[copy place] = Flag(local: local, range: copy range)
        return local
    }

    /// Notes that `temporary` takes the value of `place`, whose local holds `state`.
    mutating func noteDisplacement(
        of place: borrowing Place,
        holding state: borrowing LocalState,
        into temporary: borrowing LocalID,
    ) {
        displacements.append(Displacement(place: copy place, state: copy state, temporary: copy temporary))
    }

    /// `body` with the statements of `replacements` in place of those at each position, and with every flag kept up to
    /// date. `accesses` are the body's, and follow a move to each local that a flag speaks of.
    consuming func written(
        into body: consuming IRBody,
        replacing replacements: borrowing [StatementPosition: [Statement]],
        accesses: borrowing BodyAccesses,
    ) -> IRBody {
        // A temporary that takes a place's value takes the flag that says whether it holds one, so the place needs one.
        let handedOver = flagsHandedOver(in: body)
        let takings = takings(in: body, accesses: accesses)

        // Write each block again, with what each statement does to the flags after it.
        var written = copy body
        for index in body.blocks.indices {
            let block = BlockID(index: index)
            var statements: [Statement] = []
            for (position, statement) in body.blocks[index].statements.enumerated() {
                statements += replacements[StatementPosition(block: block, index: position)] ?? [statement]
                statements += updates(after: statement, handingOver: handedOver, takings: takings, accesses: accesses)
            }
            written.blocks[index].statements = statements
        }

        // A parameter holds its argument from the start.
        let parameters = flagged { place in
            place.local.map { body.locals[$0.index].parameterConvention != nil } ?? false
        }
        written.blocks[0].statements.insert(contentsOf: parameters.flatMap { $0.flag.starting(as: true) }, at: 0)
        written.locals += added
        return written
    }

    /// The flag of each displaced place, or part of one, whose temporary has a flag, by the flag of the temporary.
    private mutating func flagsHandedOver(in body: borrowing IRBody) -> [LocalID: LocalID] {
        var handedOver: [LocalID: LocalID] = [:]
        for displacement in displacements {
            for (part, flag) in flagged(where: { $0.local == displacement.temporary }) {
                // The part of the temporary lies at the same steps in the place, and holds a value as that part does.
                let place = displacement.place
                let source = Place(root: place.root, steps: place.steps + part.steps)
                let holder = displacement.state.state(of: source).holder
                handedOver[flag.local] = self.flag(for: holder, at: flag.range, in: body)
            }
        }
        return handedOver
    }

    /// For each reference that a move may take a flagged place through, a Bool that says whether a branch led it there.
    private mutating func takings(
        in body: borrowing IRBody,
        accesses: borrowing BodyAccesses,
    ) -> [Taking: Flag] {
        var takings: [Taking: Flag] = [:]
        for block in body.blocks {
            for case .depend(let reference, let id) in block.statements {
                guard let reference = reference.local, let access = accesses[id],
                      case .temporaryReference(_, isTaken: true) = body.locals[reference.index] else {
                    continue
                }
                for (place, flag) in flagged(where: { access.place.mustContain($0) }) {
                    let taking = Taking(reference: reference, place: place)
                    if takings[taking] == nil {
                        takings[taking] = Flag(local: newBool(in: body), range: flag.range)
                    }
                }
            }
        }
        return takings
    }

    /// The statements after `statement` that keep the flags up to date with what it does. `handedOver` gives the flag
    /// that each flag of a displaced value takes, and `takings` the Bools of the references that a move goes through.
    private func updates(
        after statement: borrowing Statement,
        handingOver handedOver: borrowing [LocalID: LocalID],
        takings: borrowing [Taking: Flag],
        accesses: borrowing BodyAccesses,
    ) -> [Statement] {
        var updates: [Statement] = []
        for effect in statement.effects {
            switch effect {
            // A local starts its life with no value, and a reference with no place.
            case .declare(let local):
                updates += flagged { $0.local == local }.flatMap { $0.flag.starting(as: false) }
                updates += sorted(takings) { $0.reference == local }.flatMap { $0.flag.starting(as: false) }

            // A place's value comes and goes with that of what the place lies in.
            case .store(let destination):
                updates += flagged { destination.place.mustContain($0) }.map { $0.flag.set(to: .constant(.bool(true))) }
            case .move(let place, _):
                if case .referent(let reference) = place.root {
                    updates += clearing(sorted(takings) { $0.reference == reference })
                } else {
                    updates += flagged { place.mustContain($0) }.map { $0.flag.set(to: .constant(.bool(false))) }
                }

            // A temporary holds what its place did.
            case .displace(_, let temporary):
                updates += flagged { $0.local == temporary }.compactMap { _, flag in
                    handedOver[flag.local].map { flag.set(to: .read(Place(root: .local($0)), at: flag.range)) }
                }

            // A branch leads a reference to the place that it gives up.
            case .depend(let reference, let id):
                guard let access = accesses[id] else {
                    preconditionFailure("a value depends on an access that begins")
                }
                updates += sorted(takings) { taking in
                    taking.reference == reference.local && access.place.mustContain(taking.place)
                }.map { $0.flag.set(to: .constant(.bool(true))) }

            // A destroyed place is asked for no value again before its local starts another life.
            case .read,
                .moveNext,
                .begin,
                .use,
                .end,
                .retire,
                .exit,
                .keepInUse,
                .destroy:
                break
            }
        }
        return updates
    }

    /// The statements that note a move through a reference: each place that the reference may lead to loses its value
    /// where one of `takings` says that it led there.
    private func clearing(_ takings: borrowing [(place: Place, flag: Flag)]) -> [Statement] {
        (copy takings).map { place, taking in
            guard let flag = flags[place] else {
                preconditionFailure("only a place with a flag is followed to a reference")
            }
            let wasTaken = Operand.read(Place(root: .local(taking.local)), at: flag.range)
            let held = Operand.read(Place(root: .local(flag.local)), at: flag.range)
            return flag.set(by: .binary(.comparison(.notEqual), held, wasTaken))
        }
    }

    /// The places that `isIncluded` includes among those with a flag, in the order the flags were added.
    private func flagged(where isIncluded: (Place) -> Bool) -> [(place: Place, flag: Flag)] {
        flags.filter { isIncluded($0.key) }.map { ($0.key, $0.value) }.sorted { $0.flag.local < $1.flag.local }
    }

    /// The place and the Bool of each of `takings` that `isIncluded` includes, in the order the Bools were added.
    private func sorted(
        _ takings: borrowing [Taking: Flag],
        where isIncluded: (Taking) -> Bool,
    ) -> [(place: Place, flag: Flag)] {
        (copy takings).filter { isIncluded($0.key) }
            .map { (place: $0.key.place, flag: $0.value) }
            .sorted { $0.flag.local < $1.flag.local }
    }

    /// Adds a Bool temporary to the locals of `body`.
    private mutating func newBool(in body: borrowing IRBody) -> LocalID {
        added.append(.temporary(.bool))
        return LocalID(index: body.locals.count + added.count - 1)
    }
}
