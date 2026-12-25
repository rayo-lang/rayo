import LLVM
import RayoCheckedModule
import RayoIR

/// The places that hold a function's locals, and the reads, writes and copies of the values in them.
extension FunctionEmitter {
    /// Emits, in the entry block, the place of each local, and returns the pointers to them in the locals' order. A
    /// parameter's place holds its argument.
    func makePlaces(with builder: borrowing Builder) -> [PointerValue] {
        var places: [PointerValue] = []
        for (index, local) in body.locals.enumerated() {
            let place = if index < declaration.parameters.count {
                parameterPlace(of: index, with: builder)
            } else if LocalID(index: index) == returned {
                pointerParameter(at: 0)
            } else {
                newSlot(of: local.type, with: builder).pointer
            }
            places.append(place)
        }
        return places
    }

    /// Emits the place of the parameter at `index`: the memory its pointer points to where it is passed one, and
    /// otherwise a slot that its scalars are stored in.
    private func parameterPlace(of index: borrowing Int, with builder: borrowing Builder) -> PointerValue {
        let llvmParameters = signature.llvmParameters(of: index)
        return switch signature.parameters[index] {
        // A value passed directly is put back together from its scalars, in a slot of its own.
        case .direct(let scalars):
            slot(
                of: body.locals[index].type,
                holding: scalars,
                passedIn: llvmParameters,
                with: builder
            ).pointer
        // A value passed in a pointer lies where it points.
        case .callerPlace, .filledSlot:
            pointerParameter(at: llvmParameters.lowerBound)
        // Only a C function takes an extended argument, and the IR gives a C function no body.
        case .extended:
            preconditionFailure("a function with a body takes no extended argument")
        }
    }

    /// Emits a new slot for a value of `type`, and the stores in it of its `scalars`, which the LLVM parameters at
    /// `llvmParameters` pass, and returns its address.
    private func slot(
        of type: consuming RayoType,
        holding scalars: borrowing [Scalar],
        passedIn llvmParameters: borrowing Range<Int>,
        with builder: borrowing Builder,
    ) -> Address {
        // Make the slot, which holds nothing yet.
        let slot = newSlot(of: type, with: builder)

        // Store each LLVM parameter where its scalar lies in the slot.
        let values = llvmParameters.map { llvmFunction.parameter(at: $0) }
        store(values, as: scalars, at: slot, with: builder)
        return slot
    }

    /// The function's LLVM parameter at `index`, which the function's signature makes a pointer.
    func pointerParameter(at index: consuming Int) -> PointerValue {
        guard let pointer = PointerValue(llvmFunction.parameter(at: index)) else {
            preconditionFailure("the signature passes a pointer in LLVM parameter \(index)")
        }
        return pointer
    }

    /// Emits, in the entry block, a stack slot for a value of `type`, and returns its address. The builder stays where
    /// it was.
    func newSlot(of type: consuming RayoType, with builder: borrowing Builder) -> Address {
        // A slot in the entry block is allocated once, however often a loop runs the code that uses it.
        let current = builder.insertionBlock
        builder.position(atEndOf: entry)
        let llvmType = types.llvmType(copy type)
        let alignment = types.alignment(of: type)

        // A slot that the fixed frame has no room for grows the stack as the function begins, outside that frame.
        let slot = if fixedFrame.makesRoom(for: types.layout(of: type).size, alignment: alignment) {
            builder.allocate(llvmType, alignment: alignment)
        } else {
            builder.allocateOutsideFrame(llvmType, alignment: alignment)
        }

        // Put the builder back where it was.
        builder.position(atEndOf: current)
        return Address(pointer: slot, type: type)
    }

    /// Emits, in the entry block, a stack slot for a value of `type` that one operation uses, and the start of the
    /// slot's life at the builder's position, and returns its address. The caller ends the slot's life once the
    /// operation is done with it, so that slots whose lives don't overlap may share memory.
    func newTemporarySlot(of type: consuming RayoType, with builder: borrowing Builder) -> Address {
        let slot = newSlot(of: type, with: builder)
        startLife(of: slot.pointer, with: builder)
        return slot
    }

    /// Emits the start of the life of the stack slot `slot`, where the build marks slots' lives.
    func startLife(of slot: borrowing PointerValue, with builder: borrowing Builder) {
        guard marksSlotLives else {
            return
        }
        builder.startLife(of: slot)
    }

    /// Emits the end of the life of the stack slot `slot`, where the build marks slots' lives.
    func endLife(of slot: borrowing PointerValue, with builder: borrowing Builder) {
        guard marksSlotLives else {
            return
        }
        builder.endLife(of: slot)
    }

    /// Emits the instructions that point at `place`, a local or the place at a pointer's address, or a part inside
    /// either, and returns its address.
    func address(of place: borrowing Place, with builder: borrowing Builder) -> Address {
        address(following: place.steps, from: address(of: place.root, with: builder), with: builder)
    }

    /// Emits the instructions that point at `root`, and returns its address.
    private func address(of root: borrowing PlaceRoot, with builder: borrowing Builder) -> Address {
        switch root {
        case .local(let local):
            return Address(pointer: places[local.index], type: body.locals[local.index].type)

        // The place at an address lies where the pointer that the local holds points.
        case .pointee(let local),
            .referent(let local):
            let holder = Address(pointer: places[local.index], type: body.locals[local.index].type)
            guard case .pointer(let pointee) = holder.type,
                  let pointer = PointerValue(whole(.place(holder), with: builder))
            else {
                preconditionFailure("the IR finds the pointee of a non-pointer")
            }
            return Address(pointer: pointer, type: pointee)
        }
    }

    /// Emits the instructions that take each of `steps` in turn from the value at `address`, and returns the address
    /// of the last.
    private func address(
        following steps: consuming [PlaceStep],
        from address: consuming Address,
        with builder: borrowing Builder,
    ) -> Address {
        var address = address
        for step in steps {
            switch step {
            // A field lies inside the value that holds it.
            case .field(let field):
                address = fieldAddress(of: field, in: address, with: builder)

            // So do an enum's tag, and each value of a case's payload.
            case .discriminant:
                address = tagAddress(in: address, with: builder)
            case .payload(let variant, let index):
                let part = types.parts(ofEnum: namedType(at: address)).payloads[variant.index][index]
                address = self.address(of: part, in: address, with: builder)

            // An element lies inside the array that holds it, at an index the IR writes or one a local holds.
            case .element(let index):
                address = elementAddress(of: index, in: address, with: builder)
            case .elementAt(let local):
                address = elementAddress(at: index(in: local, with: builder), in: address, with: builder)
            }
        }
        return address
    }

    /// Emits the load of the index that `local`, a UInt local, holds, and returns it.
    private func index(in local: borrowing LocalID, with builder: borrowing Builder) -> IntValue {
        let value = whole(.place(Address(pointer: places[local.index], type: .uint)), with: builder)
        // Lowering indexes only by a UInt local.
        return types.indexFormat.value(value)
    }

    /// Emits the instructions that take each of `steps`, a scalar's, in turn from the value at `address`, and returns
    /// the scalar's address.
    private func address(
        following steps: consuming [Scalar.Step],
        from address: consuming Address,
        with builder: borrowing Builder,
    ) -> Address {
        var address = address
        for step in steps {
            switch step {
            // A field lies inside the struct that holds it.
            case .field(let field):
                address = fieldAddress(of: field, in: address, with: builder)
            case .tag:
                address = tagAddress(in: address, with: builder)

            // An element lies inside the array that holds it.
            case .element(let index):
                address = elementAddress(of: index, in: address, with: builder)
            }
        }
        return address
    }

    /// Emits the instruction that points at the field at `field`, its place in its struct's declaration, of the
    /// struct at `address`, and returns the field's address.
    func fieldAddress(
        of field: borrowing Int,
        in address: borrowing Address,
        with builder: borrowing Builder
    ) -> Address {
        self.address(of: types.fields(of: namedType(at: address))[field], in: address, with: builder)
    }

    /// Emits the instruction that points at the tag of the enum at `address`, and returns the tag's address.
    private func tagAddress(in address: borrowing Address, with builder: borrowing Builder) -> Address {
        self.address(of: types.parts(ofEnum: namedType(at: address)).tag, in: address, with: builder)
    }

    /// Emits the instruction that points at `part` of the struct or enum at `address`, and returns the part's address.
    func address(
        of part: borrowing AggregatePart,
        in address: borrowing Address,
        with builder: borrowing Builder,
    ) -> Address {
        // Point at the element of the LLVM type that the part starts at.
        let holder = types.llvmStruct(namedType(at: address))
        let pointer = builder.fieldPointer(to: part.element, of: holder, at: address.pointer)
        return Address(pointer: pointer, type: part.type)
    }

    /// The struct or enum whose value lies at `address`.
    private func namedType(at address: borrowing Address) -> StructID {
        // Lowering steps into a field, a tag or a payload only of a struct or an enum.
        guard case .named(.structure(let id)) = address.type else {
            preconditionFailure("only a struct or an enum has named parts")
        }
        return id
    }

    /// Emits the instruction that points at the element at `index` of the array at `address`, and returns the
    /// element's address.
    func elementAddress(
        of index: consuming Int,
        in address: borrowing Address,
        with builder: borrowing Builder
    ) -> Address {
        elementAddress(at: types.indexFormat.constant(Int128(index)), in: address, with: builder)
    }

    /// Emits the instruction that points at the element at `index`, a value the program computes, of the array at
    /// `address`, and returns the element's address.
    func elementAddress(
        at index: borrowing IntValue,
        in address: borrowing Address,
        with builder: borrowing Builder
    ) -> Address {
        // Only an array has elements, which lie end to end from where it starts.
        guard case .array(_, let element) = address.type else {
            preconditionFailure("only an array has elements")
        }
        let pointer = builder.elementPointer(to: index, of: types.llvmType(element), at: address.pointer)
        return Address(pointer: pointer, type: element)
    }

    /// Emits the instructions that find the value `operand` gives, and returns it.
    func value(of operand: consuming Operand, with builder: borrowing Builder) -> OperandValue {
        switch operand {
        // An integer constant holds its value's bits, in its type's format.
        case .constant(.integer(let value, let type)):
            .constant(types.format(of: type).constant(value).anyValue, .scalar(type))

        // So does a float, whose type holds its value exactly.
        case .constant(.float(let value, let type)):
            .constant(types.floatType(of: type).constant(value).anyValue, .scalar(type))

        // A Bool constant is 1 for true and 0 for false.
        case .constant(.bool(let value)):
            .constant(types.format(of: .bool).constant(value ? 1 : 0).anyValue, .bool)

        // A read or a move finds the place; a move leaves it as it is, unread until assigned again.
        case .read(let place, _),
            .move(let place, _):
            .place(address(of: place, with: builder))
        }
    }

    /// Emits the instructions that read `operand`'s value whole, and returns it.
    func read(_ operand: consuming Operand, with builder: borrowing Builder) -> AnyValue {
        whole(value(of: operand, with: builder), with: builder)
    }

    /// Emits the load of `value` whole, where it lies in a place, and returns it.
    func whole(_ value: consuming OperandValue, with builder: borrowing Builder) -> AnyValue {
        switch value {
        // A constant is held whole already.
        case .constant(let constant, _):
            constant

        // A value lies in memory aligned as its type is, a field too, since its struct's layout keeps it so.
        case .place(let address):
            builder.load(
                types.llvmType(address.type),
                from: address.pointer,
                alignment: types.alignment(of: address.type)
            )
        }
    }

    /// Emits the loads of `scalars`, which `value` splits into, and returns what they hold, in order.
    func load(
        _ scalars: borrowing [Scalar],
        of value: consuming OperandValue,
        with builder: borrowing Builder
    ) -> [AnyValue] {
        switch value {
        // A constant is a number or a Bool, each one scalar.
        case .constant(let constant, _):
            [constant]
        // A value in a place is read one scalar at a time, from where each lies.
        case .place(let address):
            load(scalars, at: address, with: builder)
        }
    }

    /// Emits the loads of `scalars`, which the value at `address` splits into, and returns what they hold, in order.
    private func load(
        _ scalars: borrowing [Scalar],
        at address: consuming Address,
        with builder: borrowing Builder
    ) -> [AnyValue] {
        var loaded: [AnyValue] = []
        for scalar in copy scalars {
            // Find where the scalar lies.
            let scalarAddress = self.address(following: scalar.steps, from: copy address, with: builder)

            // Load it from there.
            let (type, alignment) = (types.llvmType(scalar.type), types.alignment(of: scalar.type))
            loaded.append(builder.load(type, from: scalarAddress.pointer, alignment: alignment))
        }
        return loaded
    }

    /// Emits the stores of `values`, what the `scalars` a value splits into hold, in order, in the place at `address`.
    func store(
        _ values: borrowing [AnyValue],
        as scalars: borrowing [Scalar],
        at address: consuming Address,
        with builder: borrowing Builder,
    ) {
        for (scalar, value) in zip(copy scalars, copy values) {
            // Find where the scalar lies.
            let scalarAddress = self.address(following: scalar.steps, from: copy address, with: builder)

            // Store it there.
            builder.store(value, to: scalarAddress.pointer, alignment: types.alignment(of: scalar.type))
        }
    }

    /// Build directly into the destination unless a component still needs its old contents.
    func withAggregateDestination(
        _ destination: consuming Place,
        overlapping: consuming Bool,
        with builder: borrowing Builder,
        build: borrowing (Address) -> Void
    ) {
        let address = address(of: destination, with: builder)
        guard overlapping else {
            build(address)
            return
        }

        // Finish every read before overwriting the original value.
        let slot = newTemporarySlot(of: address.type, with: builder)
        build(slot)
        copy(.place(slot), to: address, with: builder)
        endLife(of: slot.pointer, with: builder)
    }

    /// Emits the copy of `value` into the place at `destination`, which holds a value of its type: whole where it is
    /// small, and with `memcpy` where it is large, or `memmove` where the two places may partly overlap. A
    /// caller that leaves out `overlapping` promises that they are the same place or share no memory.
    func copy(
        _ value: consuming OperandValue,
        to destination: borrowing Address,
        overlapping: consuming Bool = false,
        with builder: borrowing Builder
    ) {
        switch value {
        // A large value in a place is copied byte for byte, never loaded whole.
        case .place(let source) where types.smallValueScalars(of: source.type) == nil:
            let layout = types.layout(of: source.type)
            if overlapping {
                builder.moveMemory(
                    to: destination.pointer,
                    from: source.pointer,
                    size: layout.size,
                    alignment: layout.alignment
                )
            } else {
                builder.copyMemory(
                    to: destination.pointer,
                    from: source.pointer,
                    size: layout.size,
                    alignment: layout.alignment
                )
            }

        // A small one is loaded and stored whole.
        default:
            builder.store(
                whole(value, with: builder),
                to: destination.pointer,
                alignment: types.alignment(of: destination.type)
            )
        }
    }

    /// Emits the instruction that stores `value`, a scalar of the type of the place at `address`, there.
    func store(_ value: borrowing AnyValue, at address: borrowing Address, with builder: borrowing Builder) {
        builder.store(value, to: address.pointer, alignment: types.alignment(of: address.type))
    }
}
