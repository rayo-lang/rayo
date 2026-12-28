import RayoCheckedModule
import RayoIR

/// The types of the places in one function: each local's, and each part's inside it.
struct PlaceTypes {
    let body: IRBody
    let types: TypeTable

    /// The fields of the struct at `place`.
    func fields(ofStructAt place: borrowing Place) -> [Field] {
        // Lowering steps into a field only of a struct, so the place must hold one.
        guard case .named(.structure(let id)) = type(of: place), case .structure(let structure) = types[id] else {
            preconditionFailure("only a struct has fields")
        }
        return structure.fields
    }

    /// The local that the source names `place` by, a reference included, or nil where the place lies at a pointer's
    /// address, which the compiler doesn't track.
    func namingLocal(of place: borrowing Place) -> IRLocal? {
        switch place.root {
        case .local(let local),
            .referent(let local):
            body.locals[local.index]
        case .pointee:
            nil
        }
    }

    /// The name of `place` as the source writes it, such as `e.stats.hp` or `e.slots[0]`, or nil where its local has no
    /// name in the source or it lies at a pointer's address. A place inside an element at an index a local holds is
    /// named by the array, since the IR keeps no source for the index.
    func sourceName(of place: borrowing Place) -> String? {
        // The source names neither a temporary nor a hidden local, and the IR keeps no name for the pointer a place
        // lies at.
        guard let name = namingLocal(of: place)?.name else {
            return nil
        }
        return name + writtenSteps(of: place, from: 0).text
    }

    /// How an error names `place`, a field at any depth: as the source writes it from its local, or by the field's name
    /// where a temporary holds it.
    func shownName(of place: borrowing Place) -> String {
        // A local of the source names each field inside it.
        if let name = sourceName(of: place) {
            return name
        }

        // A temporary has no name, so the innermost field stands for the place.
        guard let last = place.steps.indices.last(where: { [steps = place.steps] in steps[$0].isField }),
              case .field(let index) = place.steps[last] else {
            preconditionFailure("only a field's place is named by it")
        }
        return fields(ofStructAt: place.prefix(last))[index].name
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

    /// The type of each value that the steps of `place` go into, from its root's on.
    func enteredTypes(by place: borrowing Place) -> [RayoType] {
        place.steps.indices.map { [place = copy place] in type(of: place.prefix($0)) }
    }
}

private extension PlaceStep {
    /// Whether the step leads into a struct's field.
    var isField: Bool {
        switch self {
        case .field:
            true
        case .discriminant,
            .payload,
            .element,
            .elementAt:
            false
        }
    }
}
