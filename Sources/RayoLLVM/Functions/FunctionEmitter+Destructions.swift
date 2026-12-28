import LLVM
import RayoCheckedModule
import RayoIR

/// Destructions, each a call of the function that destroys values of the type.
extension FunctionEmitter {
    /// Emits `destruction`, whose place holds its whole value wherever it is destroyed, as the ownership stage leaves
    /// each. The cases of enums and the flag that decide it are asked first.
    func destroy(_ destruction: borrowing Destruction, in program: borrowing ModuleEmitter) {
        // One that nothing decides goes on in the same block.
        let conditions = destruction.cases.map(DestructionTest.holds) + flagTest(of: destruction)
        guard !conditions.isEmpty else {
            destroy(at: address(of: destruction.place, with: program.builder), with: program.builder)
            return
        }

        // Go around the call as soon as one of them says that the place holds nothing. An enum's tag means something
        // only where the enum around it holds the case that it lies in.
        let end = program.context.appendBlock(named: "destroy.end", to: llvmFunction)
        for condition in conditions {
            let held = program.context.appendBlock(named: "destroy.held", to: llvmFunction)
            program.builder.branch(if: value(of: condition, with: program.builder), then: held, else: end)
            program.builder.position(atEndOf: held)
        }

        // Destroy the value where it holds one.
        destroy(at: address(of: destruction.place, with: program.builder), with: program.builder)
        program.builder.branch(to: end)
        program.builder.position(atEndOf: end)
    }

    /// What a destruction asks as the program runs.
    private enum DestructionTest {
        /// Whether an enum holds the case.
        case holds(Destruction.HeldCase)
        /// Whether the flag, a Bool local, is true.
        case flag(LocalID)
    }

    /// The test of the flag of `destruction`, where it has one.
    private func flagTest(of destruction: borrowing Destruction) -> [DestructionTest] {
        switch destruction.condition {
        case .always:
            []
        case .flagged(let flag):
            [.flag(flag)]
        case .held:
            preconditionFailure("the ownership stage works out what every destruction destroys")
        }
    }

    /// Whether `test` holds where the builder stands.
    private func value(of test: borrowing DestructionTest, with builder: borrowing Builder) -> Condition {
        switch copy test {
        case .holds(let held):
            let tag = address(of: held.place.appending(.discriminant), with: builder)
            guard case .scalar(let scalar) = tag.type else {
                preconditionFailure("an enum's tag is an integer")
            }
            let format = types.format(of: scalar)
            let value = format.value(whole(.place(tag), with: builder))
            return builder.compare(.equal, value, format.constant(Int128(held.variant.index)))
        case .flag(let flag):
            let address = address(of: Place(root: .local(flag)), with: builder)
            guard let condition = Condition(whole(.place(address), with: builder)) else {
                preconditionFailure("a destruction's flag is a Bool")
            }
            return condition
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
