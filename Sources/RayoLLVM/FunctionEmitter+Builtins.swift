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
