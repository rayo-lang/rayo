import LLVM
import RayoCheckedModule

/// Maps Rayo and C calling conventions to LLVM parameter types, result types and attributes.
struct SignatureLowering {
    /// The most scalars a small value splits into.
    static let smallValueScalarLimit = 2

    let types: LLVMTypes

    /// How a function that takes `parameters` and returns a value of `resultType` passes each parameter and its
    /// result, and its LLVM type, made in `context`.
    func lower(
        _ parameters: borrowing [FunctionParameter],
        returning resultType: consuming RayoType,
        in context: borrowing Context,
    ) -> LoweredSignature {
        // Decide which arguments can leave a pointer with the callee.
        let pointers = CallPointers(
            ofFunctionTaking: parameters.map(\.type),
            returning: copy resultType,
            among: types.table
        )
        let passings = parameters.map { passing(of: $0, keepingAddress: pointers.mayKeepLentAddresses) }
        let result = passing(ofResult: copy resultType)

        // Construct the LLVM signature from the selected passing modes.
        let returnedStruct = returnedStruct(for: result, in: context)
        let type = functionType(passing: passings, returning: result, as: returnedStruct, in: context)
        return LoweredSignature(
            parameters: passings,
            resultType: resultType,
            result: result,
            type: type,
            returnedStruct: returnedStruct,
        )
    }

    /// How a C function that takes `parameters` and returns a value of `resultType` passes them in the target's C
    /// calling convention, whose caller extends the arguments `argumentExtension` says, and its LLVM type, made in
    /// `context`.
    func lowerC(
        _ parameters: borrowing [FunctionParameter],
        returning resultType: consuming RayoType,
        on argumentExtension: consuming CArgumentExtension,
        in context: borrowing Context,
    ) -> LoweredSignature {
        // Decide how the caller passes each argument, which is one scalar.
        let passings = parameters.map { cPassing(of: $0.type, on: argumentExtension) }

        // The caller reads the declared width even when the C ABI extends the return value.
        let result = ResultPassing.direct(types.scalars(of: copy resultType))

        // Construct the LLVM signature from the selected passing modes.
        let type = functionType(passing: passings, returning: result, as: nil, in: context)
        return LoweredSignature(
            parameters: passings,
            resultType: resultType,
            result: result,
            type: type,
            returnedStruct: nil,
        )
    }

    /// How a C function takes an argument of `type`, an integer, a Bool or a pointer: as itself, extended to a wider
    /// register where `argumentExtension` says the target's C calling convention has the caller extend it.
    private func cPassing(
        of type: consuming RayoType,
        on argumentExtension: borrowing CArgumentExtension
    ) -> ParameterPassing {
        let scalar = Scalar(steps: [], type: copy type)
        guard case .scalar(let scalarType) = type,
              let `extension` = argumentExtension.extension(of: scalarType) else {
            return .direct([scalar])
        }
        return .extended(scalar, `extension`)
    }

    /// Whether a value of `type` is small: whether it splits into at most `smallValueScalarLimit` scalars. A small
    /// value moves between places whole, and a larger one byte for byte.
    func isSmall(_ type: consuming RayoType) -> Bool {
        types.scalarCount(of: type) <= Self.smallValueScalarLimit
    }

    /// How `parameter` is passed. A pointer that passes it may outlive the call where its function may keep the
    /// address of a place lent to it.
    private func passing(
        of parameter: borrowing FunctionParameter,
        keepingAddress keepsAddress: consuming Bool
    ) -> ParameterPassing {
        // A mutable argument is changed in the caller's place, whatever its size.
        let type = parameter.type
        if parameter.convention == .mutable {
            return .callerPlace(pointerAttributes(to: type, access: [.noAlias], keepingAddress: keepsAddress))
        }

        // A small value is passed in its scalars, whatever the parameter's convention.
        if isSmall(type) {
            return .direct(types.scalars(of: type))
        }

        // A large value is passed as a pointer, to the place its parameter's convention calls for.
        return switch parameter.convention {
        // The caller keeps a large borrowed argument available for reading throughout the call.
        case .borrowed:
            .callerPlace(pointerAttributes(to: type, access: [.noAlias, .readOnly], keepingAddress: keepsAddress))
        // A large owned argument is copied to a slot that the callee owns, which no other argument of the call
        // reaches.
        case .owned:
            .filledSlot(pointerAttributes(to: type, access: [.noAlias], keepingAddress: keepsAddress))
        // A mutable argument is passed in the caller's place above.
        case .mutable:
            preconditionFailure("a mutable argument is passed in the caller's place above")
        }
    }

    /// How a result of `type` comes back.
    private func passing(ofResult type: consuming RayoType) -> ResultPassing {
        // Void and a small value are returned in their scalars, which LLVM returns in registers.
        if type == .void || isSmall(copy type) {
            return .direct(types.scalars(of: type))
        }

        // A large one is written to a slot the caller passes.
        let layout = types.layout(of: type)
        return .slot([
            .structReturn(types.llvmType(type)), .noAlias, .writable, .deadOnUnwind, .align(layout.alignment),
        ])
    }

    /// The attributes of a pointer, passed as an argument, to a value of `type`, with `access`, which says who reaches
    /// the value while the call runs and whether the callee writes it. A copy of the pointer may outlive the call
    /// where its function may keep the address of a place lent to it.
    private func pointerAttributes(
        to type: borrowing RayoType,
        access: borrowing [Attribute],
        keepingAddress keepsAddress: consuming Bool,
    ) -> [Attribute] {
        let layout = types.layout(of: type)
        let captures: [Attribute] = keepsAddress ? [] : [.capturesNone]
        // LLVM takes no `dereferenceable` of no bytes, which a value that takes no memory would give.
        let dereferenceable: [Attribute] = layout.size > 0 ? [.dereferenceable(layout.size)] : []
        return access + captures + [.noUndef, .nonNull] + dereferenceable + [.align(layout.alignment)]
    }

    /// The struct of no name that a result passed as `result` returns its scalars in, where it has more than one.
    private func returnedStruct(
        for result: consuming ResultPassing,
        in context: borrowing Context
    ) -> LLVM.StructType? {
        guard case .direct(let scalars) = result, scalars.count > 1 else {
            return nil
        }
        return context.structType(of: scalars.map { types.llvmType($0.type) })
    }

    /// The LLVM type of a function that takes `parameters` and gives its result back as `result`, its scalars in
    /// `returnedStruct` where it has one.
    private func functionType(
        passing parameters: consuming [ParameterPassing],
        returning result: consuming ResultPassing,
        as returnedStruct: consuming LLVM.StructType?,
        in context: borrowing Context,
    ) -> FunctionType {
        // A result slot's pointer comes first, then each parameter's scalars, or its pointer.
        var llvmParameters: [AnyType] = []
        if case .slot = result {
            llvmParameters.append(context.pointerType)
        }
        for parameter in parameters {
            llvmParameters += llvmTypes(passing: parameter, in: context)
        }

        // Put them together with what the function returns.
        let llvmResult = llvmType(returning: result, as: returnedStruct, in: context)
        return context.functionType(returning: llvmResult, taking: llvmParameters)
    }

    /// The LLVM type a function returns where its result is passed as `result`, its scalars in `returnedStruct` where
    /// it has one.
    private func llvmType(
        returning result: consuming ResultPassing,
        as returnedStruct: consuming LLVM.StructType?,
        in context: borrowing Context,
    ) -> AnyType {
        // A result of more than one scalar returns the struct of them.
        if let returnedStruct {
            return returnedStruct.anyType
        }
        // One of one scalar returns it.
        if case .direct(let scalars) = result, scalars.count == 1 {
            return types.llvmType(scalars[0].type)
        }
        // One of none, or one written to a slot, returns nothing.
        return context.voidType
    }

    /// The types of the LLVM parameters that `parameter` passes in.
    private func llvmTypes(passing parameter: borrowing ParameterPassing, in context: borrowing Context) -> [AnyType] {
        switch parameter {
        case .direct(let scalars):
            scalars.map { types.llvmType($0.type) }
        case .extended(let scalar, _):
            [types.llvmType(scalar.type)]
        case .callerPlace, .filledSlot:
            [context.pointerType]
        }
    }
}
