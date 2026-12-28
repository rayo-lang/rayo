import LLVM
import RayoCheckedModule
import RayoIR

/// Destructions, each a call of the function that destroys values of the type.
extension FunctionEmitter {
    /// Emits `destruction`, whose place holds its whole value wherever it is destroyed, as the ownership stage leaves
    /// each. A flag that decides it is asked first.
    func destroy(_ destruction: borrowing Destruction, in program: borrowing ModuleEmitter) {
        switch destruction.condition {
        case .always:
            destroy(at: address(of: destruction.place, with: program.builder), with: program.builder)

        case .flagged(let flag):
            // Go around the call where the flag says that the place holds nothing.
            let flagAddress = address(of: Place(root: .local(flag)), with: program.builder)
            guard let condition = Condition(whole(.place(flagAddress), with: program.builder)) else {
                preconditionFailure("a destruction's flag is a Bool")
            }
            let held = program.context.appendBlock(named: "destroy.held", to: llvmFunction)
            let end = program.context.appendBlock(named: "destroy.end", to: llvmFunction)
            program.builder.branch(if: condition, then: held, else: end)

            // Destroy the value where it holds one.
            program.builder.position(atEndOf: held)
            destroy(at: address(of: destruction.place, with: program.builder), with: program.builder)
            program.builder.branch(to: end)
            program.builder.position(atEndOf: end)

        case .held:
            preconditionFailure("the ownership stage works out what every destruction destroys")
        }
    }

    /// Emits the loop that destroys the elements of `elements`, those left in a loop's array, the last first. Elements
    /// with nothing to destroy need none.
    func drop(_ elements: borrowing RemainingElements, in program: borrowing ModuleEmitter) {
        let array = address(of: Place(root: .local(elements.array)), with: program.builder)
        guard case .array(let count, let element) = array.type, types.table.needsDestroying(element) else {
            return
        }

        // Count down in a slot of its own, a UInt, from the array's count to the first index left.
        let format = types.indexFormat
        let end = newTemporarySlot(of: .uint, with: program.builder)
        store(format.constant(Int128(count)).anyValue, at: end, with: program.builder)
        let header = program.context.appendBlock(named: "drop.header", to: llvmFunction)
        let body = program.context.appendBlock(named: "drop.body", to: llvmFunction)
        let exit = program.context.appendBlock(named: "drop.end", to: llvmFunction)
        program.builder.branch(to: header)

        // The header goes on to the body while an element is left, and past the loop once none is.
        program.builder.position(atEndOf: header)
        let past = format.value(whole(.place(end), with: program.builder))
        let first = index(in: elements.counter, with: program.builder)
        let isDone = program.builder.compare(.unsignedGreaterEqual, first, past)
        program.builder.branch(if: isDone, then: exit, else: body)

        // The body destroys the last element left. The count is above 0 there, so taking 1 from it never overflows.
        program.builder.position(atEndOf: body)
        let last = program.builder.subtract(past, format.constant(1))
        store(last.anyValue, at: end, with: program.builder)
        destroy(at: elementAddress(at: last, in: array, with: program.builder), with: program.builder)
        program.builder.branch(to: header)

        // The code after the loop goes on once every element is destroyed, and the count's life ends.
        program.builder.position(atEndOf: exit)
        endLife(of: end.pointer, with: program.builder)
    }

    /// Emits the call that destroys the value at `address`.
    private func destroy(at address: borrowing Address, with builder: borrowing Builder) {
        guard let function = destroyFunctions[address.type] else {
            preconditionFailure("each type whose values are destroyed has a function that destroys them")
        }
        _ = builder.call(
            function.function,
            [address.pointer.anyValue],
            parameterAttributes: function.signature.parameterAttributes,
        )
    }
}
