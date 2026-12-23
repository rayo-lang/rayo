internal import CLLVM

/// An LLVM integer value, which carries its width with it.
public struct IntValue: ValueHandle, Equatable {
    let ref: LLVMValueRef

    /// Takes `ref` as an integer, which it must be.
    init(unchecked ref: consuming LLVMValueRef) {
        self.ref = ref
    }

    /// Returns `value` as an integer, of whatever width it has, or nil where it is of another type.
    public init?(_ value: borrowing some ValueHandle) {
        let value = value.anyValue
        guard value.type.integerWidth != nil else {
            return nil
        }
        self.init(unchecked: value.ref)
    }

    public var anyValue: AnyValue { AnyValue(ref) }

    public var bitWidth: Int { Int(LLVMGetIntTypeWidth(LLVMTypeOf(ref))) }

    /// The integer's value, sign-extended from its width, where it is a constant at most 64 bits wide.
    public var constantValue: Int64? {
        LLVMIsAConstantInt(ref) != nil && bitWidth <= 64 ? LLVMConstIntGetSExtValue(ref) : nil
    }
}
