internal import CLLVM

/// What a comparison of two floating-point numbers tests. A NaN is not equal to anything, itself included, and is
/// neither less nor greater.
public enum FloatPredicate: Equatable, Sendable {
    case equal
    case notEqual
    case less
    case lessEqual
    case greater
    case greaterEqual

    /// LLVM's name for the test. An ordered predicate fails where an operand is a NaN, and an unordered one holds.
    var llvmPredicate: LLVMRealPredicate {
        switch self {
        case .equal:
            LLVMRealOEQ
        case .notEqual:
            LLVMRealUNE
        case .less:
            LLVMRealOLT
        case .lessEqual:
            LLVMRealOLE
        case .greater:
            LLVMRealOGT
        case .greaterEqual:
            LLVMRealOGE
        }
    }
}
