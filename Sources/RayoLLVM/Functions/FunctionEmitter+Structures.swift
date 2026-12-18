import LLVM
import RayoCheckedProgram
import RayoIR

/// Builds structs and enum cases in their destination.
extension FunctionEmitter {
    /// Writes only the active case's payload when a tag selects a variant.
    func build(
        _ id: consuming StructID, tag: consuming Int? = nil, from arguments: consuming [CallArgument],
        into destination: consuming Place?,
        with builder: borrowing Builder,
    ) {
        let fields = arguments.map { value(of: $0, with: builder) }

        // A struct that no place takes is dropped, and reading its fields changed nothing.
        guard let destination else { return }

        // A struct is built in its destination, unless a field reads it, which a field written before would
        // change. Such a struct is built in a new slot, then copied in.
        let address = address(of: destination, with: builder)
        let readsDestination = anyOf(arguments, overlaps: destination)
        let target = readsDestination ? newTemporarySlot(of: address.type, with: builder) : address
        let start = if let tag, let cases = types.table[id].cases {
            writeTag(tag, for: cases, into: target, with: builder)
        } else {
            0
        }
        for (index, field) in fields.enumerated() {
            copy(field, to: fieldAddress(of: start + index, in: target, with: builder), with: builder)
        }

        // A struct built in a new slot is copied into its destination once every field is read, and the slot's life
        // ends.
        guard readsDestination else { return }
        copy(.place(target), to: address, with: builder)
        endLife(of: target.pointer, with: builder)
    }

    /// Returns the first logical field of the selected payload.
    private func writeTag(
        _ tag: borrowing Int, for cases: borrowing [EnumCase], into target: consuming Address,
        with builder: borrowing Builder,
    ) -> Int {
        let scalar = EnumCase.tagType(forCount: cases.count)
        let value = types.format(of: scalar).constant(Int128(copy tag)).anyValue
        let field = fieldAddress(of: 0, in: consume target, with: builder)
        copy(.constant(value, .scalar(scalar)), to: field, with: builder)
        return cases[copy tag].fields.lowerBound
    }
}
