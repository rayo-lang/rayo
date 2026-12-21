import LLVM
import RayoCheckedModule
import RayoIR

/// Builds structs and enum cases in their destination.
extension FunctionEmitter {
    /// Writes only the active case's payload when a tag selects a variant.
    func build(
        _ id: consuming StructID,
        tag: consuming Int? = nil,
        from arguments: consuming [CallArgument],
        into destination: consuming Place?,
        with builder: borrowing Builder,
    ) {
        guard let destination else {
            return
        }

        // Preserve the old aggregate when a field reads from it.
        let fields = arguments.map { value(of: $0, with: builder) }
        let overlaps = anyOf(arguments, overlaps: destination)
        let cases = types.table[consume id].cases
        withAggregateDestination(destination, overlapping: overlaps, with: builder) { target in
            // The tag selects the first logical field of an enum payload.
            let start = if let tag, let cases {
                writeTag(tag, for: cases, into: target, with: builder)
            } else {
                0
            }

            // Store only the fields supplied by this constructor.
            for (index, field) in fields.enumerated() {
                let address = fieldAddress(of: start + index, in: target, with: builder)
                copy(field, to: address, with: builder)
            }
        }
    }

    /// Returns the first logical field of the selected payload.
    private func writeTag(
        _ tag: borrowing Int,
        for cases: borrowing [EnumCase],
        into target: consuming Address,
        with builder: borrowing Builder,
    ) -> Int {
        let scalar = EnumCase.tagType(forCount: cases.count)
        let value = types.format(of: scalar).constant(Int128(copy tag)).anyValue
        let field = fieldAddress(of: 0, in: consume target, with: builder)
        copy(.constant(value, .scalar(scalar)), to: field, with: builder)
        return cases[copy tag].fields.lowerBound
    }
}
