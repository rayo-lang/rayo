import RayoCheckedModule
import RayoSource

/// A part that a block hands on, while the branches that give the value around it are lowered.
struct HandedOnPart {
    /// The steps from the value to the part.
    let steps: [CheckedPlaceStep]
    let type: RayoType
    /// Where the source writes the part.
    let range: SourceLocation

    /// The index of the scope that ends the block's temporaries, and so what a branch makes the value in.
    let scope: Int
}

/// Lowers a part of a value that some branches lend and others make, where a block ends in the part. Only the branch
/// that runs knows whether the part may stay where it lies, so each branch has a reference lead to the part itself.
extension FunctionLowering {
    /// Has `reference`, which `destination` is the whole of, refer to `place`, a part of `type` which the source writes
    /// at `range` and which the innermost block hands on.
    mutating func handOn(
        _ place: borrowing CheckedPlace,
        of type: consuming RayoType,
        at range: consuming SourceLocation,
        through reference: borrowing LocalID,
        into destination: consuming Destination,
    ) {
        guard case .temporary(let value) = place.root else {
            preconditionFailure("a block hands on only a part of what its own branches give")
        }

        // Have each branch that gives the value lead to the part in it. A block around this one may hand on a part of
        // that part in turn.
        let part = HandedOnPart(steps: place.steps, type: type, range: range, scope: innermostStatement)
        handedOnParts[copy reference, default: []].append(part)
        compute(value, into: destination)
        handedOnParts[copy reference]?.removeLast()
    }

    /// The place that `reference` is to lead to where a branch gives `value`, and `parts`, the innermost last, are
    /// handed on, each a part of the next and the last a part of `value`.
    mutating func place(
        ofPartsHandedOn parts: borrowing [HandedOnPart],
        in value: borrowing CheckedExpr,
        namedBy reference: borrowing LocalID,
    ) -> Place {
        // A value that the branch lends keeps the part where it lies.
        if case .place(let lent, .lend) = value.kind {
            var place = self.place(of: lent, namedBy: copy reference)
            for part in (copy parts).reversed() {
                place = self.place(of: part, in: place)
            }
            return place
        }

        // One that the branch makes gives up each part before the block that hands it on ends the rest.
        var holder = temporary(holding: value, endingWith: parts.last?.scope)
        for index in parts.indices.reversed() {
            let part = parts[index]
            let source = place(of: part, in: Place(root: .local(holder)))
            holder = newTemporary(
                part.type,
                at: part.range,
                endingWith: index > 0 ? parts[index - 1].scope : nil,
                namedBy: index > 0 ? nil : copy reference,
            ) { $0.builder.emit(.operand(.move(source, at: part.range)), into: $1, range: part.range) }
        }
        return Place(root: .local(holder))
    }

    /// The place of `part` in the value that `place` holds.
    private mutating func place(of part: borrowing HandedOnPart, in place: borrowing Place) -> Place {
        var steps = place.steps
        for step in part.steps {
            steps.append(self.step(step))
        }
        return Place(root: place.root, steps: steps)
    }
}
