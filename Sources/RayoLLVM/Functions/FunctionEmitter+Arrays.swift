import LLVM
import RayoCheckedModule
import RayoIR
import RayoSource

/// Arrays, which an array operation builds in its destination one element at a time.
extension FunctionEmitter {
    /// Emits the instructions that fill the array in `destination` with `count` copies of the value of `filling`, as it
    /// was before the first copy. An array that takes no memory needs none.
    func fill(
        _ destination: consuming Place?,
        withCopiesOf filling: consuming Operand,
        count: consuming UInt64,
        in program: borrowing ModuleEmitter,
    ) {
        // Find the value, and note the place it lies in, if any.
        let sourcePlace = filling.place
        let source = value(of: filling, with: program.builder)

        // An array that no place takes is dropped: its value was computed into the operand already, so nothing is
        // left to emit.
        guard let destination else {
            return
        }
        let array = address(of: destination, with: program.builder)

        // An array that takes no memory has nothing to fill, and a loop over each of its elements might never end.
        guard types.layout(of: array.type).size > 0 else {
            return
        }

        // A value that no element's copy can change is read where it lies.
        guard let sourcePlace, bodyAccesses.mayOverlap(sourcePlace, destination) else {
            fillElements(of: array, withCopiesOf: source, count: count, in: program)
            return
        }

        // Any other is copied out first, since the copy into one element could change what the next one reads.
        let kept = newTemporarySlot(of: source.type, with: program.builder)
        copy(source, to: kept, with: program.builder)
        fillElements(of: array, withCopiesOf: .place(kept), count: count, in: program)
        endLife(of: kept.pointer, with: program.builder)
    }

    /// Emits the loop that copies `source`, which lies apart from the array at `array`, into each of the array's
    /// `count` elements. The loop is the same few instructions for an array of any count.
    private func fillElements(
        of array: borrowing Address,
        withCopiesOf source: consuming OperandValue,
        count: consuming UInt64,
        in program: borrowing ModuleEmitter,
    ) {
        // The loop counts the elements it has filled in a slot of its own, a UInt, as an index is, from 0.
        let format = types.indexFormat
        let filled = newTemporarySlot(of: .uint, with: program.builder)
        store(format.constant(0).anyValue, at: filled, with: program.builder)
        let header = program.context.appendBlock(named: "fill.header", to: llvmFunction)
        let body = program.context.appendBlock(named: "fill.body", to: llvmFunction)
        let end = program.context.appendBlock(named: "fill.end", to: llvmFunction)
        program.builder.branch(to: header)

        // The header goes on to the body while an element is left to fill, and past the loop once none is.
        program.builder.position(atEndOf: header)
        let index = format.value(whole(.place(filled), with: program.builder))
        let isFull = program.builder.compare(.unsignedGreaterEqual, index, format.constant(Int128(count)))
        program.builder.branch(if: isFull, then: end, else: body)

        // The body copies the value into the element at the index, and counts it.
        program.builder.position(atEndOf: body)
        copy(source, to: elementAddress(at: index, in: array, with: program.builder), with: program.builder)
        store(program.builder.add(index, format.constant(1)).anyValue, at: filled, with: program.builder)
        program.builder.branch(to: header)

        // The code after the array goes on once the loop has filled it, and the count's life ends.
        program.builder.position(atEndOf: end)
        endLife(of: filled.pointer, with: program.builder)
    }

    /// Emits the check that `value`, a UInt, is an index into an array of `count` elements, at the builder's position.
    /// The check panics with `index out of range` where the value is `count` or more, in every build, and leaves the
    /// builder in a new block.
    func checkIndex(
        _ value: consuming AnyValue,
        below count: consuming UInt64,
        at range: borrowing SourceLocation,
        in program: borrowing ModuleEmitter,
    ) {
        let format = types.indexFormat
        let isPastEnd = program.builder.compare(
            .unsignedGreaterEqual,
            format.value(value),
            format.constant(Int128(count))
        )
        panics.panic(if: isPastEnd, .indexOutOfRange, at: range, in: program)
    }

    /// Emits the instructions that add 1 to the index in `counter`, a UInt local, which lies below an array's count, so
    /// the sum never overflows.
    func advance(_ counter: consuming LocalID, with builder: borrowing Builder) {
        let next = builder.add(index(in: counter, with: builder), types.indexFormat.constant(1))
        store(next.anyValue, at: address(of: Place(root: .local(counter)), with: builder), with: builder)
    }

    /// Emits the instructions that build an array of the values of `elements`, in order, in `destination`.
    func build(
        arrayOf elements: borrowing [Operand],
        into destination: consuming Place?,
        with builder: borrowing Builder
    ) {
        guard let destination else {
            return
        }

        // Preserve the old array when an element reads from it.
        let values = elements.map { value(of: $0, with: builder) }
        let overlaps = elements.contains { $0.place.map { bodyAccesses.mayOverlap($0, destination) } ?? false }
        withAggregateDestination(destination, overlapping: overlaps, with: builder) { target in
            for (index, value) in values.enumerated() {
                let element = elementAddress(of: UInt64(index), in: target, with: builder)
                copy(value, to: element, with: builder)
            }
        }
    }
}
