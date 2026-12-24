internal import CLLVM

/// An LLVM integer value of `Width`.
public struct IntValue<Width: IntegerWidth>: IntegerHandle, Equatable {
    let ref: LLVMValueRef

    /// Takes `ref` as an integer of `Width`, which it must be.
    init(unchecked ref: LLVMValueRef) {
        self.ref = ref
    }

    /// Returns `value` as an integer of `Width`, or nil where it is of another type.
    public init?(_ value: some ValueHandle) {
        // A value of another type, or an integer of another width, isn't one of these.
        guard value.anyValue.type.integerWidth == Width.bitWidth else {
            return nil
        }
        self.init(unchecked: value.anyValue.ref)
    }

    public var anyValue: AnyValue { AnyValue(ref) }

    public var bitWidth: Int { Int(Width.bitWidth) }

    /// The integer's value, sign-extended from its width, where it is a constant.
    public var constantValue: Int64? {
        LLVMIsAConstantInt(ref) == nil ? nil : LLVMConstIntGetSExtValue(ref)
    }
}
