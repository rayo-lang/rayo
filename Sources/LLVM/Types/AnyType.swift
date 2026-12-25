internal import CLLVM

/// An LLVM type of any kind.
public struct AnyType: TypeHandle, Equatable {
    let ref: LLVMTypeRef

    init(_ ref: LLVMTypeRef) {
        self.ref = ref
    }

    public var anyType: AnyType { self }

    /// The type as LLVM IR writes it, such as `i64`, or a named struct's definition.
    public var text: String { takeMessage(LLVMPrintTypeToString(ref)) }

    /// Whether this is the type of a function's result when it returns nothing.
    public var isVoid: Bool { LLVMGetTypeKind(ref) == LLVMVoidTypeKind }

    /// Whether this is one of the types of IEEE 754 numbers that `TypeMaker` makes.
    public var isFloatingPoint: Bool {
        LLVMGetTypeKind(ref) == LLVMFloatTypeKind || LLVMGetTypeKind(ref) == LLVMDoubleTypeKind
    }

    /// The width of this type in bits, where it is an integer type.
    public var integerWidth: UInt32? {
        LLVMGetTypeKind(ref) == LLVMIntegerTypeKind ? LLVMGetIntTypeWidth(ref) : nil
    }
}
