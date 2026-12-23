internal import CLLVM

/// An LLVM integer type, which carries its width with it.
public struct IntegerType: TypeHandle, Equatable {
    private let ref: LLVMTypeRef

    init(_ ref: consuming LLVMTypeRef) {
        self.ref = ref
    }

    public var anyType: AnyType { AnyType(ref) }

    public var bitWidth: Int { Int(LLVMGetIntTypeWidth(ref)) }

    /// The constant of this type that holds `value`'s low bits, as many as the type is wide, of a width up to 128.
    public func constant(_ value: consuming Int128) -> IntValue {
        // Split the bits into 64-bit words, the low word first, as LLVM reads them.
        let bits = UInt128(bitPattern: value)
        let words = [UInt64(truncatingIfNeeded: bits), UInt64(truncatingIfNeeded: bits >> 64)]

        // Make the constant, which leaves out the bits that the type has no room for.
        return IntValue(unchecked: words.withUnsafeBufferPointer {
            LLVMConstIntOfArbitraryPrecision(ref, UInt32($0.count), $0.baseAddress)
        })
    }
}
