import RayoCheckedModule
import RayoIR

/// The types of the places in one function: each local's, and each part's inside it.
struct PlaceTypes {
    let body: IRBody
    let types: TypeTable

    /// A mutable match pointer always refers to its binding. User pointers can point anywhere.
    func tracked(_ place: consuming Place) -> Place? {
        guard case .pointee(let pointer) = place.root else {
            return consume place
        }
        guard let binding = body.mutableBindings[pointer] else {
            return nil
        }
        return Place(root: .local(binding), steps: place.steps)
    }

    /// The fields of the struct at `place`. Lowering steps into a field only of a struct, so the place must hold one.
    func fields(ofStructAt place: borrowing Place) -> [Field] {
        types.fields(of: type(of: place))
    }

    /// The name of `place` as the source writes it, such as `e.stats.hp` or `e.slots[0]`, or nil where its local is a
    /// temporary or it lies at a pointer's address. A place inside an element at an index a local holds is named by the
    /// array, since the IR keeps no source for the index.
    func sourceName(of place: borrowing Place) -> String? {
        // A temporary has no name in the source, and the IR keeps none for the pointer a place lies at.
        guard let local = place.local, case .source(let name, _, _, _) = body.locals[local.index] else {
            return nil
        }
        return name + writtenSteps(of: place, from: 0).text
    }

    /// The name of `place` as the source writes it from the value its first `depth` steps lead to, such as `stats.hp`
    /// or `inner[0].n`, or nil where the source can't write it so: where it starts at an element of that value, or an
    /// index a local holds leads to it.
    func partName(of place: borrowing Place, after depth: borrowing Int) -> String? {
        // A part named from the value that holds it starts with a field.
        guard depth < place.steps.count, case .field = place.steps[depth] else {
            return nil
        }
        let written = writtenSteps(of: place, from: depth)
        guard written.reachesPlace else {
            return nil
        }

        // The name starts with the field's own, without the `.` that joins it to the value that holds it.
        return String(written.text.dropFirst())
    }

    /// The steps of `place` from its step at `depth` on, as the source writes them after the value they start from,
    /// such as `.stats.hp` or `[0].n`, and whether they reach the place. They stop before an element at an index a
    /// local holds, since the IR keeps no source for the index.
    private func writtenSteps(
        of place: borrowing Place,
        from depth: borrowing Int
    ) -> (text: String, reachesPlace: Bool) {
        var text = ""
        for step in place.steps.indices.dropFirst(depth) {
            // Each field takes its name from the struct that holds it, and each element its index, where the IR
            // writes it.
            switch place.steps[step] {
            case .field(let index):
                text += "." + fields(ofStructAt: place.prefix(step))[index].name
            case .discriminant:
                return (text, false)
            case .payload(let variant, let index):
                text += ".\(variant.name)[\(index)]"
            case .element(let index):
                text += "[\(index)]"
            case .elementAt:
                return (text, false)
            }
        }
        return (text, true)
    }

    /// The type of the value at `place`.
    func type(of place: borrowing Place) -> RayoType {
        place.type(in: body, types: types)
    }
}
