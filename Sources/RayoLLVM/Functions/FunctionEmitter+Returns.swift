import LLVM
import RayoCheckedModule
import RayoIR

/// Returns, which give the function's result back as its signature says.
extension FunctionEmitter {
    /// Emits the return of `result`'s value, a value of the type the function returns, or of nothing where there is
    /// no `result`, which the function then returns.
    mutating func emitReturn(_ result: consuming Operand?, with builder: borrowing Builder) {
        // A `return` without an operand ends a function that returns nothing in `ret void`.
        guard let result else {
            return returnScalars([], with: builder)
        }

        // Any other return gives the value back as the signature passes it.
        let value = value(of: result, with: builder)
        switch signature.result {
        // A result passed directly returns its scalars.
        case .direct(let scalars):
            returnScalars(load(scalars, of: value, with: builder), with: builder)
        // One written to a slot is copied there.
        case .slot:
            returnInSlot(value, with: builder)
        }
    }

    /// Readies the block that every `return` goes on to, or gives nil where no slot's life has to end there.
    func makeSharedReturn(in program: borrowing ModuleEmitter) -> SharedReturn? {
        // Only a build that marks slots' lives has any to end.
        guard marksSlotLives else {
            return nil
        }

        // Find the slots that a pointer may still reach, which nothing ends before the return, in one order in every
        // build. A parameter's place, and the result's, outlive the function or were given no start.
        let locals = bodyAccesses.addressedLocals.filter { local in
            local.index >= declaration.parameters.count && local != returned
        }
        let slots = locals.sorted().map { places[$0.index] }
        guard !slots.isEmpty else {
            return nil
        }
        return SharedReturn(block: program.context.appendBlock(named: "return", to: llvmFunction), slots: slots)
    }

    /// Emits the code of the shared return, where there is one, once every `return` of the body has been emitted. It
    /// lets the slots it ends share memory with others once the function is inlined.
    func emitSharedReturn(with builder: borrowing Builder) {
        guard let sharedReturn else {
            return
        }
        builder.position(atEndOf: sharedReturn.block)

        // Nothing goes on to it in a function that never returns.
        let arrivals = sharedReturn.arrivals
        guard let first = arrivals.first else {
            return builder.unreachable()
        }

        // Take each scalar of the result from the block the code came from.
        let scalars = first.scalars.indices.map { index in
            builder.merge(arrivals.map { (value: $0.scalars[index], from: $0.from) })
        }
        let result = directResult(of: scalars, with: builder)

        // End the slots' lives, then return.
        for slot in sharedReturn.slots {
            endLife(of: slot, with: builder)
        }
        emitReturn(ofDirect: result, with: builder)
    }

    /// Emits the return of `scalars`, which the function's result splits into, or of nothing where there are none. They
    /// are already loaded, since the slot they lay in may end its life before the function returns.
    private mutating func returnScalars(_ scalars: consuming [AnyValue], with builder: borrowing Builder) {
        // Where slots' lives have to end first, go on to the return that ends them.
        if let block = sharedReturn?.block {
            sharedReturn?.arrivals.append((scalars, from: builder.insertionBlock))
            return builder.branch(to: block)
        }

        // Anywhere else, return from here.
        emitReturn(ofDirect: directResult(of: scalars, with: builder), with: builder)
    }

    /// Emits what puts `scalars` together into the one value that the LLVM function returns, and gives that value: nil
    /// for none, the scalar itself for one, and a struct of them all for more.
    private func directResult(of scalars: consuming [AnyValue], with builder: borrowing Builder) -> AnyValue? {
        // One scalar, or none, returns as it is.
        guard let returnedStruct = signature.returnedStruct else {
            return scalars.first
        }

        // More return in the signature's struct.
        var aggregate = returnedStruct.poison
        for (index, scalar) in scalars.enumerated() {
            aggregate = builder.insertValue(scalar, into: aggregate, at: index)
        }
        return aggregate.anyValue
    }

    /// Emits the instruction that returns `result` in registers, or nothing where there is none.
    private func emitReturn(ofDirect result: consuming AnyValue?, with builder: borrowing Builder) {
        if let result {
            builder.return(result)
        } else {
            builder.returnVoid()
        }
    }

    /// Emits the copy of `value` into the slot the caller passes for the result, unless it lies there already, and
    /// the return of nothing.
    private mutating func returnInSlot(_ value: consuming OperandValue, with builder: borrowing Builder) {
        // The slot is the first LLVM parameter, ahead of the arguments.
        let slot = Address(pointer: pointerParameter(at: 0), type: declaration.result)
        // A value built in the slot is there already.
        if case .place(let address) = value, address.pointer == slot.pointer {
            return returnScalars([], with: builder)
        }

        // Any other value is copied into the slot.
        copy(value, to: slot, with: builder)
        returnScalars([], with: builder)
    }

    /// The local of `body`, the body of `declaration`, that every `return` returns whole, whose place is then the
    /// caller's result slot, so the value is built where the caller takes it. Nil where the result isn't written to a
    /// slot, as `result` says, or the returns return different values.
    static func returnedLocal(
        of body: borrowing IRBody,
        declaredAs declaration: borrowing FunctionDeclaration,
        passing result: consuming ResultPassing,
    ) -> LocalID? {
        // A result returned directly has no slot to build it in.
        guard case .slot = result else {
            return nil
        }

        // Gather what each `return` gives the whole of: a local, or nil for anything else.
        var returned: Set<LocalID?> = []
        for block in body.blocks {
            if case .return(let operand) = block.terminator {
                returned.insert(operand.flatMap(Self.wholeLocal))
            }
        }

        // Every `return` must give the whole of one local of the result's type, which isn't a parameter, whose
        // place is the caller's.
        guard returned.count == 1, let local = returned.first ?? nil else {
            return nil
        }
        let isResult = body.locals[local.index].type == declaration.result
        return local.index >= declaration.parameters.count && isResult ? local : nil
    }

    /// The local `operand` reads or moves the whole of, or nil where it is a constant, a part of a local or a place at
    /// a pointer's address.
    private static func wholeLocal(of operand: consuming Operand) -> LocalID? {
        switch operand {
        case .read(let place, _),
            .move(let place, _):
            place.steps.isEmpty ? place.local : nil
        case .constant:
            nil
        }
    }
}
