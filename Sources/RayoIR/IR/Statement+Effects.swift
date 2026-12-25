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
        case .compute(let destination, let value, _):
            Self.forEachEffect(computing: value, storingIn: destination, visit)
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
        case .otherTargetRead(let local):
            visit(.otherTargetRead(local))
        }
    }

    /// Lends `visit` what a computation of `value` does, storing it in `destination` where it has one: it finds its
    /// operands' values and runs, holding the accesses a call passes, before it finds its destination and stores the
    /// value there.
    private static func forEachEffect(
        computing value: borrowing Rvalue,
        storingIn destination: consuming Destination?,
        _ visit: borrowing (Effect) -> Void,
    ) {
        value.forEachOperand { operand in operand.forEachEffect(visit) }
        value.forEachAccess { access in visit(.use(access)) }

        guard let destination else {
            return
        }
        destination.place.forEachFindingRead(at: destination.range, visit)
        visit(.store(destination))
    }
}
