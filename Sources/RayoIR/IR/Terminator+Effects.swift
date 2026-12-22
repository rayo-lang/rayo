extension Terminator {
    /// What the terminator does to places, in the order it does them.
    public var effects: [Effect] {
        var effects: [Effect] = []
        appendEffects(to: &effects)
        return effects
    }

    /// Adds each of the terminator's effects to `effects` in turn. The walk and the append compile together here, so an
    /// array of a whole body's effects costs no call for each effect.
    public func appendEffects(to effects: inout [Effect]) {
        forEachEffect { effects.append($0) }
    }

    /// Lends `visit` each of the terminator's effects in turn: it finds its operand's value, where it has one, and a
    /// return then leaves the function.
    func forEachEffect(_ visit: borrowing (Effect) -> Void) {
        operand?.forEachEffect(visit)
        guard case .return = self else {
            return
        }
        visit(.exit)
    }
}
