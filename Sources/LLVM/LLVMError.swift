internal import CLLVM

/// A fault in a module or in the code that builds it: never one in the program the module compiles.
public struct LLVMError: Error, Equatable, CustomStringConvertible {
    public var message: String

    /// Preserve LLVM's explanation when a caller reports the error.
    public var description: String { message }

    public init(message: String) {
        self.message = message
    }
}

/// Returns the text of a message LLVM hands back, and disposes of the message.
func takeMessage(_ message: UnsafeMutablePointer<CChar>?) -> String {
    // LLVM gives no message where it has nothing to say.
    guard let message else { return "" }
    defer { LLVMDisposeMessage(message) }
    return String(cString: message)
}

/// Returns the message of an error LLVM hands back, and disposes of the error.
func takeMessage(_ error: LLVMErrorRef) -> String {
    let message = LLVMGetErrorMessage(error)!
    defer { LLVMDisposeErrorMessage(message) }
    return String(cString: message)
}
