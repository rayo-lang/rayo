import RayoCheckedProgram

/// How LLVM handles a call to a function, a struct initializer, or an enum case.
enum CallTarget {
    /// Emit a call to a function declared in the LLVM module.
    case function(DeclaredFunction)
    /// Write the arguments directly into the struct's fields.
    case primaryInitializer(StructID)
    /// Write the case tag and its payload directly into the enum's storage.
    case enumCase(StructID, tag: Int)
}
