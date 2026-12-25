import LLVM
import RayoCheckedModule
import RayoIR

/// Builds structs and enum cases in their destination.
extension FunctionEmitter {
    /// Emits the stores that build a struct in `destination`, each of whose fields takes the argument at its place.
    func buildStruct(
        from arguments: consuming [CallArgument],
        into destination: consuming Place?,
        with builder: borrowing Builder,
    ) {
        build(from: arguments, into: destination, with: builder) { target, values in
            for (index, value) in values.enumerated() {
                copy(value, to: fieldAddress(of: index, in: target, with: builder), with: builder)
            }
        }
    }

    /// Emits the stores that build a value of the case at `tag` among those of the enum `id` in `destination`: the
    /// tag, and that case's payload alone, whose values take the arguments in turn.
    func buildCase(
        at tag: consuming Int,
        of id: borrowing StructID,
        from arguments: consuming [CallArgument],
        into destination: consuming Place?,
        with builder: borrowing Builder,
    ) {
        // The tag is the case's index, as an integer of the tag's type.
        let (tag, parts) = (tag, types.parts(ofEnum: id))
        guard case .scalar(let scalar) = parts.tag.type else {
            preconditionFailure("an enum's tag is an integer")
        }
        let value = types.format(of: scalar).constant(Int128(tag)).anyValue

        // Store the tag, then the payload.
        build(from: arguments, into: destination, with: builder) { target, values in
            copy(.constant(value, parts.tag.type), to: address(of: parts.tag, in: target, with: builder), with: builder)
            for (part, value) in zip(parts.payloads[tag], values) {
                copy(value, to: address(of: part, in: target, with: builder), with: builder)
            }
        }
    }

    /// Reads `arguments`, and lends `store` their values and the address to build the struct or enum at, where
    /// `destination` says that one is built.
    private func build(
        from arguments: consuming [CallArgument],
        into destination: consuming Place?,
        with builder: borrowing Builder,
        storing store: borrowing (Address, [OperandValue]) -> Void,
    ) {
        // A value that no place takes isn't built.
        guard let destination else {
            return
        }

        // Preserve the old aggregate when a field reads from it.
        let values = arguments.map { value(of: $0, with: builder) }
        let overlaps = anyOf(arguments, overlaps: destination)
        withAggregateDestination(destination, overlapping: overlaps, with: builder) { target in
            store(target, values)
        }
    }
}
