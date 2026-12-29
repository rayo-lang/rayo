import RayoCheckedModule
import RayoIR
import RayoSource

/// Works out what each destruction in a function's body destroys, which lowering leaves to the moves on the paths that
/// reach it. A place that holds its value on every path is destroyed as it is, and one that holds none on any path
/// isn't destroyed. One that holds a value on only some paths has a flag, which the code sets as it runs. A value that
/// gave up some of its parts is destroyed a part at a time.
struct DestructionResolver {
    private let places: PlaceTypes
    /// The statements that take the place of each destruction and displacement, by where it is.
    private var replacements: [StatementPosition: [Statement]] = [:]
    private var flags = DestructionFlags()

    /// The body of `places` with every destruction resolved. A destruction that no path reaches is left out.
    static func resolved(_ places: borrowing PlaceTypes) -> IRBody {
        // Most bodies destroy nothing.
        let body = places.body
        guard body.destroysValues else {
            return body
        }

        // Follow what each place with something to destroy holds. Nothing else in the body decides a destruction.
        let locals = body.locals.indices.map { LocalID(index: $0) }
        let owners = Set(locals.filter { [places = copy places] in places.ownsDestroyable($0) })
        let accesses = BodyAccesses(body, followingMovesTo: owners.contains)
        let states = DataflowSolver.solve(
            from: InitializationState(entering: body),
            through: body,
            effects: BodyEffects(body) { $0.changesValue(in: owners, of: body, accesses: accesses) },
            knowing: accesses,
        )

        // Decide each destruction by what holds just before it, and then write the flags that they ask.
        var resolver = DestructionResolver(places: copy places)
        for index in body.blocks.indices {
            resolver.resolve(BlockID(index: index), by: states)
        }
        return resolver.flags.written(into: body, replacing: resolver.replacements, accesses: accesses)
    }

    private init(places: consuming PlaceTypes) {
        self.places = places
    }

    /// Resolves each destruction and displacement in `block`, where `states` gives what holds at each point.
    private mutating func resolve(
        _ block: consuming BlockID,
        by states: borrowing DataflowResults<InitializationState>,
    ) {
        // Take those of a block that no path reaches out of it.
        let statements = places.body.blocks[block.index].statements
        for index in statements.indices where statements[index].destroysOrDisplaces {
            replacements[StatementPosition(block: block, index: index)] = []
        }

        // Replace each of the others by what is left to do.
        states.walk(block) { point, state in
            guard statements.indices.contains(point), statements[point].destroysOrDisplaces else {
                return
            }
            let position = StatementPosition(block: copy block, index: point)
            replacements[position] = resolved(statements[point], where: state)
        }
    }

    /// The statements that do what `statement`, a destruction or a displacement, comes to where `state` holds.
    private mutating func resolved(
        _ statement: borrowing Statement,
        where state: borrowing InitializationState,
    ) -> [Statement] {
        switch copy statement {
        case .destroy(let destruction):
            guard let local = destruction.place.local else {
                preconditionFailure("lowering destroys only what a local holds")
            }
            return destructions(of: destruction, holding: state[local]).map(Statement.destroy)

        // A place that holds nothing has no value to take out.
        case .displace(let place, let temporary, _):
            guard let local = place.local else {
                return [copy statement]
            }
            let held = state[local]
            guard held.state(of: place).state.holdsValueOnSomePath else {
                return []
            }
            flags.noteDisplacement(of: place, holding: held, into: temporary)
            return [copy statement]

        default:
            preconditionFailure("only a destruction or a displacement is resolved")
        }
    }

    /// The destructions that `destruction` comes to where its local holds `state`, each of a place that holds its whole
    /// value wherever it is destroyed.
    private mutating func destructions(
        of destruction: borrowing Destruction,
        holding state: borrowing LocalState,
    ) -> [Destruction] {
        // Destroy a value that gave up no part at once, wherever it is held.
        let (place, cases, range) = (destruction.place, destruction.cases, destruction.range)
        if destruction.extent == .value, state.firstPart(movedFrom: place) == nil {
            let (holder, held) = state.state(of: place)
            guard held.holdsValueOnSomePath else {
                return []
            }
            let condition: Destruction.Condition =
                held.isInitialized ? .always : .flagged(flags.flag(for: holder, at: range, in: places.body))
            return [Destruction(of: place, inside: cases, when: condition, at: range)]
        }

        // Go through the parts of any other, last declared first.
        return parts(of: place, holding: state).flatMap { heldCase, parts in
            let destroyable = parts.filter { places.types.needsDestroying(places.type(of: $0)) }
            return destroyable.reversed().flatMap { part in
                let inside = cases + (heldCase.map { [$0] } ?? [])
                return destructions(of: Destruction(of: part, inside: inside, at: range), holding: state)
            }
        }
    }

    /// The parts of the value in `place`, in the order of their declarations: a struct's fields, or the payload of each
    /// case that an enum may hold, beside the case that the program must find there first. A part that moved out on
    /// every path, as `state` has them, tells the only case, which then needs no test.
    private func parts(
        of place: borrowing Place,
        holding state: borrowing LocalState,
    ) -> [(heldCase: Destruction.HeldCase?, parts: [Place])] {
        guard case .named(.structure(let id)) = places.type(of: place) else {
            preconditionFailure("only a struct or an enum gives up a part of its value")
        }
        switch places.types[id] {
        case .structure(let structure):
            return [(nil, structure.fields.indices.map { [place = copy place] in place.appending(.field($0)) })]
        case .enumeration(let enumeration):
            guard let moved = state.part(movedOnEveryPathFrom: place) else {
                return enumeration.cases.enumerated().map { [place = copy place] index, item in
                    let variant = EnumCaseID(index: index, name: item.name)
                    return (Destruction.HeldCase(variant, in: place), payload(of: variant, in: enumeration, at: place))
                }
            }
            guard case .payload(let variant, _) = moved.steps[place.steps.count] else {
                preconditionFailure("an enum gives up only parts of its payload")
            }
            return [(nil, payload(of: variant, in: enumeration, at: place))]
        }
    }

    /// The parts of the payload that the case `variant` of `enumeration`, which lies at `place`, holds.
    private func payload(
        of variant: borrowing EnumCaseID,
        in enumeration: borrowing EnumType,
        at place: borrowing Place,
    ) -> [Place] {
        enumeration.cases[variant.index].payload.indices.map { [variant = copy variant, place = copy place] in
            place.appending(.payload(variant, $0))
        }
    }
}

/// Where a statement is in a function's body.
struct StatementPosition: Hashable {
    let block: BlockID
    /// The statement's place among its block's.
    let index: Int
}

extension IRBody {
    /// Whether some statement of the body destroys what a place holds, other than the elements that a loop left.
    var destroysValues: Bool {
        blocks.contains { $0.statements.contains(where: \.destroysOrDisplaces) }
    }
}

private extension Statement {
    /// Whether the statement destroys what a place holds, or takes it out to be destroyed.
    var destroysOrDisplaces: Bool {
        switch self {
        case .destroy,
            .displace:
            true
        case .compute,
            .declare,
            .retire,
            .begin,
            .end,
            .depend,
            .keepInUse,
            .leaveOnOtherTarget,
            .forkOnOtherTargets,
            .drop:
            false
        }
    }
}

private extension PlaceTypes {
    /// Whether `local` owns a value with something to destroy.
    func ownsDestroyable(_ local: borrowing LocalID) -> Bool {
        let local = body.locals[local.index]
        return !local.isReference && types.needsDestroying(local.type)
    }
}

private extension Effect {
    /// Whether the effect may change what one of `owners` holds, or which of them a reference that lowering added to
    /// `body` leads to.
    func changesValue(
        in owners: borrowing Set<LocalID>,
        of body: borrowing IRBody,
        accesses: borrowing BodyAccesses,
    ) -> Bool {
        switch self {
        case .move(let place, _):
            switch place.root {
            case .local(let local):
                owners.contains(local)
            case .referent(let reference):
                !accesses.localsTaken(through: reference).isDisjoint(with: owners)
            case .pointee:
                false
            }
        case .store(let destination):
            destination.place.local.map(owners.contains) ?? false
        case .declare(let local),
            .retire(let local):
            owners.contains(local) || body.locals[local.index].isReference
        // Only a move through the reference can take a value out of the place that the access found.
        case .depend(let reference, let id):
            if let reference = reference.local, accesses[id]?.kind == .locate {
                !accesses.localsTaken(through: reference).isDisjoint(with: owners)
            } else {
                false
            }
        case .destroy,
            .displace:
            true
        case .read,
            .moveNext,
            .begin,
            .use,
            .end,
            .exit,
            .keepInUse:
            false
        }
    }
}
