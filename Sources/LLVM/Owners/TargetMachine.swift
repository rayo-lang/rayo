internal import CLLVM

/// LLVM's code generator for a target, the host's unless it was made for another, which optimises modules and writes
/// their object code.
public struct TargetMachine: ~Copyable {
    let ref: LLVMTargetMachineRef
    /// The triple that names what the machine compiles for, which is the host's unless the machine was made for
    /// another.
    public let triple: String
    /// LLVM's name for the target it resolved the triple to, such as `x86-64` or `aarch64`. Every spelling of a
    /// processor gives the same name, so `arm64` and `aarch64` both give `aarch64`.
    public let targetName: String
    /// Whether the machine compiles for Windows, which its triple names as the operating system.
    public var compilesForWindows: Bool { triple.contains("-windows") }
    /// Whether the machine optimises the machine code it generates. `optimize(_:)` optimises a module's IR either way.
    public let optimizes: Bool

    public init(optimizes: Bool) throws(LLVMError) {
        try self.init(optimizes: optimizes, triple: takeMessage(LLVMGetDefaultTargetTriple()))
    }

    /// A machine that compiles for `triple`, which must name a target that the host's own registers, such as the
    /// host's processor on another operating system.
    public init(optimizes: Bool, triple: String) throws(LLVMError) {
        // A host whose target LLVM couldn't register has no machine.
        if let nativeTargetError { throw LLVMError(message: nativeTargetError) }

        // Find LLVM's target for the triple, or throw LLVM's reason it has none.
        var target: LLVMTargetRef?
        var error: UnsafeMutablePointer<CChar>?
        guard LLVMGetTargetFromTriple(triple, &target, &error) == 0, let target else {
            throw LLVMError(message: "LLVM can't target '\(triple)': \(takeMessage(error))")
        }

        // A generic CPU, like a C compiler's default, lets an executable built here run on any machine with the
        // same triple. Position-independent code links into the position-independent executables that clang
        // makes by default on Linux.
        ref = LLVMCreateTargetMachine(target, triple, "", "",
                                      optimizes ? LLVMCodeGenLevelDefault : LLVMCodeGenLevelNone,
                                      LLVMRelocPIC, LLVMCodeModelDefault)

        // Unoptimised code takes fast instruction selection, which costs far less for each block than the global
        // selection AArch64 defaults to. What it can't select goes to the full selector.
        if !optimizes {
            LLVMSetTargetMachineGlobalISel(ref, 0)
            LLVMSetTargetMachineFastISel(ref, 1)
        }

        self.triple = triple
        targetName = String(cString: LLVMGetTargetName(target))
        self.optimizes = optimizes
    }

    deinit {
        LLVMDisposeTargetMachine(ref)
    }

    /// Sets `module`'s triple and data layout to the host's, which optimisation and code generation read.
    public func configure(_ module: borrowing Module) {
        LLVMSetTarget(module.ref, triple)
        let layout = LLVMCreateTargetDataLayout(ref)
        LLVMSetModuleDataLayout(module.ref, layout)
        LLVMDisposeTargetData(layout)
    }

    /// How many bytes a pointer takes on the target.
    public var pointerSize: Int {
        let layout = LLVMCreateTargetDataLayout(ref)
        defer { LLVMDisposeTargetData(layout) }
        return Int(LLVMPointerSize(layout))
    }

    /// Runs over `module` the optimisations a C compiler runs at -O2.
    public func optimize(_ module: borrowing Module) throws(LLVMError) {
        // Keep inlining from filling a frame that the machine limits.
        keepLargeFramesApart(in: module)

        // Run clang's -O2 pipeline, which reads the host's details from this machine.
        let earlierErrors = module.reportedErrorCount
        let options = LLVMCreatePassBuilderOptions()
        defer { LLVMDisposePassBuilderOptions(options) }
        let error = LLVMRunPasses(module.ref, "default<O2>", ref, options)

        // A pipeline that ran reports no error; one that didn't throws LLVM's message for it.
        guard let error else { return }
        throw module.error("LLVM couldn't optimise \(module.name):", detail: takeMessage(error),
                           reportedAfter: earlierErrors)
    }

    /// Writes the object code of `module`, whose optimisation is over, and returns it. On a machine that limits a
    /// function's frame, the module's functions are changed first, to allocate the slots that don't fit as they run.
    public func objectCode(of module: borrowing Module) throws(LLVMError) -> [UInt8] {
        // Keep each function's frame within what the machine allows, past which LLVM ends the process.
        fitFrames(of: module)

        // Have LLVM write the object code into a buffer of its own, and fail with its report where it can't.
        let earlierErrors = module.reportedErrorCount
        var buffer: LLVMMemoryBufferRef?
        var error: UnsafeMutablePointer<CChar>?
        guard LLVMTargetMachineEmitToMemoryBuffer(ref, module.ref, LLVMObjectFile, &error, &buffer) == 0,
              let buffer else {
            throw module.error("LLVM couldn't write the object code of \(module.name):", detail: takeMessage(error),
                               reportedAfter: earlierErrors)
        }

        // Copy the object code out of LLVM's buffer, which goes once it is copied.
        defer { LLVMDisposeMemoryBuffer(buffer) }
        let bytes = UnsafeRawBufferPointer(start: LLVMGetBufferStart(buffer), count: LLVMGetBufferSize(buffer))
        return Array(bytes)
    }
}
