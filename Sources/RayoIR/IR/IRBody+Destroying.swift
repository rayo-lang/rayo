import RayoCheckedModule
import RayoSource

extension IRBody {
    /// The body of the function that destroys a value of `type` where it lies, in the first of the body's locals, which
    /// its caller passes `mutable`: the type's own `deinit` runs and then destroys the parts, or, for a type without
    /// one, the parts are destroyed, last declared first. `types` holds the program's types, and `functions` its
    /// functions.
    public static func destroying(
        _ type: borrowing RayoType,
        among types: borrowing TypeTable,
        calling functions: borrowing FunctionTable,
    ) -> IRBody {
        // The value lies in the caller's place.
        let value = LocalID(index: 0)
        let parameter = IRLocal.source(
            name: "self",
            kind: .parameter(.mutable),
            type: copy type,
            range: .generated,
        )

        // Destroy it as its type says.
        switch copy type {
        case .array:
            return destroyingElements(of: value, declaredAs: parameter)
        case .named(.structure(let id)):
            if let deinitializer = functions.deinitializer(of: id) {
                return running(deinitializer, on: value, declaredAs: parameter)
            }
            return destroyingParts(of: value, declaredAs: parameter, in: types[id], among: types)
        case .scalar,
            .pointer,
            .void:
            preconditionFailure("a \(copy type) has nothing to destroy")
        }
    }

    /// The body that runs `deinitializer` on `value`, which takes the value and destroys its parts.
    private static func running(
        _ deinitializer: consuming FunctionID,
        on value: borrowing LocalID,
        declaredAs parameter: consuming IRLocal,
    ) -> IRBody {
        let argument = Operand.move(Place(root: .local(copy value)), at: .generated)
        let call = Rvalue.call(.function(deinitializer), arguments: [.operand(argument)])
        let statement = Statement.compute(destination: nil, value: call, range: .generated)
        return IRBody(locals: [parameter], blocks: [BasicBlock(statements: [statement], terminator: .return(nil))])
    }

    /// The body that destroys each element of the array `value`, the last first.
    private static func destroyingElements(
        of value: borrowing LocalID,
        declaredAs parameter: consuming IRLocal,
    ) -> IRBody {
        // Every element is one that a loop from the first index has left.
        let first = LocalID(index: 1)
        let destination = Destination(Place(root: .local(first)), at: .generated)
        let statements: [Statement] = [
            .declare(first),
            .compute(
                destination: destination,
                value: .operand(.constant(.integer(0, .uint))),
                range: .generated,
            ),
            .drop(RemainingElements(in: copy value, from: first), at: .generated),
        ]
        return IRBody(
            locals: [parameter, .temporary(.uint)],
            blocks: [BasicBlock(statements: statements, terminator: .return(nil))],
        )
    }

    /// The body that destroys the parts of `value`, a struct or an enum of `type`.
    private static func destroyingParts(
        of value: borrowing LocalID,
        declaredAs parameter: consuming IRLocal,
        in type: borrowing NamedType,
        among types: borrowing TypeTable,
    ) -> IRBody {
        let place = Place(root: .local(copy value))
        switch type {
        // A struct holds every field.
        case .structure(let structure):
            let steps = structure.fields.enumerated().map { (step: PlaceStep.field($0), type: $1.type) }
            let statements = destructions(of: steps, in: place, among: types)
            return IRBody(locals: [parameter], blocks: [BasicBlock(statements: statements, terminator: .return(nil))])

        // An enum holds the payload of its case, which its tag tells.
        case .enumeration(let enumeration):
            return IRBody(locals: [parameter], blocks: blocks(destroying: enumeration, in: place, among: types))
        }
    }

    /// The blocks that destroy the payload that `place`, an enum of `enumeration`, holds.
    private static func blocks(
        destroying enumeration: borrowing EnumType,
        in place: borrowing Place,
        among types: borrowing TypeTable,
    ) -> [BasicBlock] {
        // The first block asks the tag, and the second returns.
        let end = BlockID(index: 1)
        var blocks = [
            BasicBlock(statements: [], terminator: .goto(end)),
            BasicBlock(statements: [], terminator: .return(nil)),
        ]

        // A case with nothing to destroy goes on to the end, and any other has a block of its own.
        var targets: [SwitchTarget] = []
        for (index, item) in enumeration.cases.enumerated() {
            let variant = EnumCaseID(index: index, name: item.name)
            let steps = item.payload.enumerated().map { (step: PlaceStep.payload(variant, $0), type: $1.type) }
            let statements = destructions(of: steps, in: place, among: types)
            if !statements.isEmpty {
                targets.append(SwitchTarget(value: Int128(index), block: BlockID(index: blocks.count)))
                blocks.append(BasicBlock(statements: statements, terminator: .goto(end)))
            }
        }
        let tag = Operand.read(place.appending(.discriminant), at: .generated)
        blocks[0].terminator = .switchInt(tag, cases: targets, otherwise: end)
        return blocks
    }

    /// The statements that destroy each of `parts` of the value in `place` that has something to destroy, last first.
    private static func destructions(
        of parts: borrowing [(step: PlaceStep, type: RayoType)],
        in place: borrowing Place,
        among types: borrowing TypeTable,
    ) -> [Statement] {
        let destroyed = (copy parts).filter { [types = copy types] in types.needsDestroying($0.type) }
        return destroyed.reversed().map { [place = copy place] part in
            .destroy(Destruction(of: place.appending(part.step), when: .always, at: .generated))
        }
    }
}

private extension SourceLocation {
    /// Where nothing in the source is. No code of a function that destroys a value reports an error or a panic of its
    /// own, so nothing shows it.
    static let generated: SourceLocation = {
        let start = SourceCoordinate(line: 1, column: 1, offset: 0)
        return SourceLocation(start, start)
    }()
}
