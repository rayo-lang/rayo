internal import CLLVM

/// Whether something holds, as an LLVM integer of one bit: what a comparison gives, and what a branch or a `select`
/// takes.
public struct Condition: ValueHandle, Equatable {
    let ref: LLVMValueRef

    /// Takes `ref` as a condition, which must be an integer of one bit.
    init(unchecked ref: consuming LLVMValueRef) {
        self.ref = ref
    }

    /// Returns `value` as a condition, or nil where it isn't an integer of one bit.
    public init?(_ value: borrowing some ValueHandle) {
        let value = value.anyValue
        guard value.type.integerWidth == 1 else {
            return nil
        }
        self.init(unchecked: value.ref)
    }

    public var anyValue: AnyValue { AnyValue(ref) }
}
