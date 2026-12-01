import LLVM
import Testing
@testable import RayoLLVM

struct PointerSizeTests {
    @Test(arguments: Build.allCases)
    func `a target whose pointers aren't 8 bytes, as every pointer's layout takes, is refused`(build: Build) {
        let refusal = LLVMError(message: "rayoc lays out a pointer in 8 bytes, but '\(ilp32Triple)' has 4-byte ones")
        #expect(throws: refusal) {
            _ = try ProgramModule(for: build, triple: ilp32Triple)
        }
    }
}

/// A triple of the host's processor whose pointers take 4 bytes, which the host's own LLVM target compiles for.
#if arch(arm64)
private let ilp32Triple = "arm64_32-apple-watchos"
#else
private let ilp32Triple = "x86_64-unknown-linux-gnux32"
#endif
