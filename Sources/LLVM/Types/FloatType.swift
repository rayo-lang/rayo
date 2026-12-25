internal import CLLVM

/// An LLVM type of IEEE 754 binary floating-point numbers.
public struct FloatType: TypeHandle, Equatable {
    private let ref: LLVMTypeRef

    init(_ ref: consuming LLVMTypeRef) {
        self.ref = ref
    }

    public var anyType: AnyType { AnyType(ref) }

    /// The width of the type in bits: 32 or 64, as `TypeMaker` makes no other.
    public var bitWidth: Int { LLVMGetTypeKind(ref) == LLVMFloatTypeKind ? 32 : 64 }

    /// The constant of this type that holds `value`, rounded to nearest where the type can't hold it exactly.
    public func constant(_ value: consuming Double) -> FloatValue {
        FloatValue(unchecked: LLVMConstReal(ref, value))
    }
}
