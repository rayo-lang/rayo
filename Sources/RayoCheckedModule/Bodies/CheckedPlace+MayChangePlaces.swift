extension CheckedPlace {
    /// Whether naming the place may change a place: its root's value, the pointer it lies at, or an index in it may.
    var mayChangePlaces: Bool {
        // Ask the value that the place starts from, where it starts from one.
        let rootChangesPlaces = switch root {
        case .temporary(let value),
            .pointee(let value, _):
            value.mayChangePlaces
        case .local:
            false
        }

        // Ask the index of each element on the way.
        return rootChangesPlaces || steps.contains { step in
            guard case .element(let index, _, _) = step else {
                return false
            }
            return index.mayChangePlaces
        }
    }
}
