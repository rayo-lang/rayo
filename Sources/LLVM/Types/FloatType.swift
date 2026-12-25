internal import CLLVM

/// An LLVM type of IEEE 754 binary floating-point numbers.
public struct FloatType: TypeHandle, Equatable {
    private let ref: LLVMTypeRef

    init(_ ref: consuming LLVMTypeRef) {
        self.ref = ref
    }

    public var anyType: AnyType { AnyType(ref) }

    /// The constant of this type that holds `value`, rounded to nearest where the type can't hold it exactly.
    public func constant(_ value: consuming Double) -> FloatValue {
        FloatValue(unchecked: LLVMConstReal(ref, value))
    }
}
