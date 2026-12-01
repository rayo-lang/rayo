import LLVM
import RayoCheckedProgram
import RayoIR
import RayoSource

/// Calls of the prelude's built-ins.
extension FunctionEmitter {
    /// Emits a call of `builtin` with `arguments`, which the source makes at `range`, and stores its result in
    /// `destination` when there is one.
    func call(
        _ builtin: Builtin, passing arguments: [CallArgument], into destination: Place?, at range: SourceRange,
        in program: borrowing ProgramEmitter,
    ) {
        switch builtin {
        // A conversion between the integer types runs in place, with no call.
        case .conversion(let source, let target):
            convert(arguments[0], from: source, to: target, into: destination, at: range, in: program)

        // The runtime prints a value of each scalar type with a function of its own.
        case .print(let scalar):
            call(runtimeDeclarations.print(scalar, in: program.module), passing: arguments, into: destination,
                 with: program.builder)

        // Taking an address calls nothing: the access the call passes found the place, and its address is the result.
        case .address:
            guard case .place(let place) = value(of: arguments[0], with: program.builder) else {
                preconditionFailure("lowering passes the place whose address is taken as an access")
            }
            keep(place.pointer.anyValue, in: destination, with: program.builder)

        // Offsetting a pointer steps over whole values of its pointee, which lie end to end, as an array's elements do.
        case .advanced(let pointee):
            advance(arguments[0], by: arguments[1], over: pointee, into: destination, with: program.builder)

        // A distance counts the values of the pointee between two addresses.
        case .distance(let pointee):
            measure(from: arguments[0], to: arguments[1], over: pointee, into: destination, at: range, in: program)

        // Every LLVM pointer has one type, whatever it points to, so a cast keeps the pointer as it is.
        case .cast:
            let pointer = whole(value(of: arguments[0], with: program.builder), with: program.builder)
            keep(pointer, in: destination, with: program.builder)
        }
    }

    /// Emits the pointer that `pointer` passes, moved on by as many values of `pointee` as `count` passes, and stores
    /// it in `destination` when there is one.
    private func advance(
        _ pointer: CallArgument, by count: CallArgument, over pointee: RayoType, into destination: Place?,
        with builder: borrowing Builder,
    ) {
        guard let start = PointerValue(whole(value(of: pointer, with: builder), with: builder)),
              let steps = AnyIntValue(whole(value(of: count, with: builder), with: builder))
        else { preconditionFailure("the verifier passes 'advanced(by:)' a pointer and an Int") }
        let moved = builder.elementPointer(to: steps, of: types.llvmType(pointee), at: start)
        keep(moved.anyValue, in: destination, with: builder)
    }

    /// Emits how many values of `pointee` lie from the pointer that `start` passes to the one that `end` passes, which
    /// the source measures at `range`, and stores it in `destination` when there is one.
    private func measure(
        from start: CallArgument, to end: CallArgument, over pointee: RayoType, into destination: Place?,
        at range: SourceRange, in program: borrowing ProgramEmitter,
    ) {
        let startAddress = address(passedBy: start, with: program.builder)
        let endAddress = address(passedBy: end, with: program.builder)

        // The bytes between the two are an Int, which overflows as Int arithmetic does, and dividing them by the
        // pointee's size, which checking makes nonzero, rounds toward zero.
        let bytes = operators.emit(.subtract(.checked), endAddress, startAddress, of: .int, at: range, in: program)
        let size = types.format(of: .int).constant(Int128(types.layout(of: pointee).size)).anyValue
        let count = operators.emit(.divide(.checked), bytes, size, of: .int, at: range, in: program)
        keep(count, in: destination, with: program.builder)
    }

    /// The address that the pointer `argument` passes, as an Int.
    private func address(passedBy argument: CallArgument, with builder: borrowing Builder) -> AnyValue {
        guard let pointer = PointerValue(whole(value(of: argument, with: builder), with: builder)) else {
            preconditionFailure("the verifier passes a pointer where a pointer's method takes one")
        }
        return builder.address(of: pointer, as: types.format(of: .int).type).anyValue
    }

    /// Emits the conversion of `argument`, an integer of type `source`, to the integer type `target`, which the source
    /// makes at `range`, and stores the converted value in `destination` when there is one.
    private func convert(
        _ argument: CallArgument, from source: ScalarType, to target: ScalarType, into destination: Place?,
        at range: SourceRange, in program: borrowing ProgramEmitter,
    ) {
        let integer = whole(value(of: argument, with: program.builder), with: program.builder)
        let converted = operators.emitConversion(of: integer, from: source, to: target, at: range, in: program)
        keep(converted, in: destination, with: program.builder)
    }
}
