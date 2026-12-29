import RayoSource

extension Statement {
    /// What the statement does to places, accesses and locals' lives, in the order it does them.
    public var effects: [Effect] {
        var effects: [Effect] = []
        appendEffects(to: &effects)
        return effects
    }

    /// Adds each of the statement's effects to `effects` in turn. The walk and the append compile together here, so an
    /// array of a whole body's effects costs no call for each effect.
    public func appendEffects(to effects: inout [Effect]) {
        forEachEffect { effects.append($0) }
    }

    /// Lends `visit` each of the statement's effects in turn.
    public func forEachEffect(_ visit: borrowing (Effect) -> Void) {
        switch self {
        case .compute(let destination, let value, let range):
            Self.forEachEffect(computing: value, at: range, storingIn: destination, visit)
        // An access finds its place where it begins.
        case .begin(let id, let access):
            access.place.forEachFindingRead(at: access.range, visit)
            visit(.begin(id, access))
        case .end(let id):
            visit(.end(id))
        case .depend(let place, let id):
            visit(.depend(place, on: id))
        case .declare(let local):
            visit(.declare(local))
        case .retire(let local):
            visit(.retire(local))
        case .keepInUse(let local):
            visit(.keepInUse(local))
        // The path is no part of what this target runs.
        case .leaveOnOtherTarget:
            break
        // What the other runs do is no part of what this target runs, but what they read stays in use until here.
        case .forkOnOtherTargets(let fork):
            for local in fork.runs.readLocals {
                visit(.keepInUse(local))
            }
        // A drop finds the elements left, and takes what the array still holds.
        case .drop(let elements, let range):
            elements.next.forEachFindingRead(at: range, visit)
            visit(.move(elements.holder, at: range))
        // A destruction asks its flag first, where it has one.
        case .destroy(let destruction):
            if case .flagged(let flag) = destruction.condition {
                visit(.read(Place(root: .local(flag)), at: destruction.range))
            }
            destruction.place.forEachFindingRead(at: destruction.range, visit)
            visit(.destroy(destruction.place))
        case .displace(let place, let temporary, let range):
            place.forEachFindingRead(at: range, visit)
            visit(.displace(place, into: temporary))
        }
    }

    /// Lends `visit` what a computation of `value`, which the source writes at `range`, does, storing it in
    /// `destination` where it has one: it finds its operands' values and runs, holding the accesses a call passes,
    /// before it finds its destination and stores the value there.
    private static func forEachEffect(
        computing value: borrowing Rvalue,
        at range: borrowing SourceLocation,
        storingIn destination: consuming Destination?,
        _ visit: borrowing (Effect) -> Void,
    ) {
        // Find the operands' values, and run.
        value.forEachOperand { operand in operand.forEachEffect(visit) }
        value.forEachAccess { access in visit(.use(access)) }
        value.forEachTakingEffect(at: range, visit)

        // Store the value where a place takes it.
        guard let destination else {
            return
        }
        destination.place.forEachFindingRead(at: destination.range, visit)
        visit(.store(destination))
    }
}
