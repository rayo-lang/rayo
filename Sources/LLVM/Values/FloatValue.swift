internal import CLLVM

/// An LLVM value of an IEEE 754 binary floating-point type.
public struct FloatValue: ValueHandle, Equatable {
    let ref: LLVMValueRef

    /// Takes `ref` as a floating-point number, which it must be.
    init(unchecked ref: consuming LLVMValueRef) {
        self.ref = ref
    }

    /// Returns `value` as a floating-point number, of whatever width it has, or nil where it is of another type.
    public init?(_ value: borrowing some ValueHandle) {
        let value = value.anyValue
        guard value.type.isFloatingPoint else {
            return nil
        }
        self.init(unchecked: value.ref)
    }

    public var anyValue: AnyValue { AnyValue(ref) }

    public var bitWidth: Int { FloatType(LLVMTypeOf(ref)).bitWidth }
}
