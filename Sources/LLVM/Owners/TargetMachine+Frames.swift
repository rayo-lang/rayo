internal import CLLVM

/// The limit that some machines put on a function's fixed frame, which holds the stack slots that LLVM knows the sizes
/// of.
extension TargetMachine {
    /// The most bytes LLVM puts in one function's fixed frame for this machine, or nil where it puts any number.
    /// Windows on arm64 tells its unwinder a frame's size in 24 bits of 16-byte units, so LLVM ends the whole process,
    /// with no error to catch, at a fixed frame of 256 MiB or more.
    var largestFrame: Int? {
        let isArm64 = triple.hasPrefix("aarch64") || triple.hasPrefix("arm64")
        return isArm64 && compilesForWindows ? (1 << 28) - 1 : nil
    }

    /// The most bytes that the slots of a function may take where optimisation may inline it on a machine that limits
    /// frames. Thousands of such functions fit in one frame together.
    private static var largestInlinedSlots: Int { 1 << 16 }

    /// Has optimisation leave each function of `module` with large slots a frame of its own, on a machine that limits
    /// frames. Inlined, such functions could fill the frame of the one that calls them, though calls made one after
    /// another use the same stack.
    func keepLargeFramesApart(in module: borrowing Module) {
        // Most machines limit no frame.
        guard largestFrame != nil else {
            return
        }

        // Keep the calls of each function whose slots are large.
        let layout = LLVMCreateTargetDataLayout(ref)!
        defer { LLVMDisposeTargetData(layout) }
        for function in module.functions {
            let size = FixedSlot.all(of: function).reduce(0) { $0 + $1.largestSize(in: layout) }
            if size > Self.largestInlinedSlots {
                function.add([.neverInlined])
            }
        }
    }

    /// Moves out of each function's fixed frame, in `module`, the stack slots that the frame has no room for on this
    /// machine. Optimisation has to be over by then, since it changes which slots a function has.
    func fitFrames(of module: borrowing Module) {
        // Most machines limit no frame.
        guard let largestFrame else {
            return
        }

        // Beside its slots, a fixed frame holds the registers a function saves and the values it spills, which take
        // far less than the mebibyte left for them here.
        let room = largestFrame - (1 << 20)

        // Fit the frame of each function that the module defines.
        let layout = LLVMCreateTargetDataLayout(ref)!
        defer { LLVMDisposeTargetData(layout) }
        for function in module.functions {
            fitFrame(of: function, in: room, layout: layout)
        }
    }

    /// Moves out of the fixed frame of `function` each stack slot that doesn't fit in `room` bytes beside those before
    /// it. `layout` gives the size of each slot's type.
    private func fitFrame(
        of function: borrowing Function,
        in room: borrowing Int,
        layout: borrowing LLVMTargetDataRef,
    ) {
        var used = 0
        for slot in FixedSlot.all(of: function) {
            let size = slot.largestSize(in: layout)
            if used + size <= room {
                used += size
            } else {
                slot.moveOutsideFrame()
            }
        }
    }
}

/// A stack slot of a function's entry block whose size LLVM knows, which it so puts in the function's fixed frame.
private struct FixedSlot {
    private let ref: LLVMValueRef
    /// How many values of its type the slot holds.
    private let count: UInt64

    /// The slots that the fixed frame of `function` holds, which its entry block allocates. A function without one is
    /// only declared.
    static func all(of function: borrowing Function) -> [FixedSlot] {
        function.blocks.first?.instructions.compactMap { FixedSlot($0) } ?? []
    }

    /// The slot that `instruction` allocates, or nil where it allocates none or takes a count that only running the
    /// function gives.
    private init?(_ instruction: borrowing Instruction) {
        guard instruction.opcode == .allocate,
              let count = LLVMIsAConstantInt(instruction.operand(at: 0).ref) else {
            return nil
        }
        ref = instruction.anyValue.ref
        self.count = LLVMConstIntGetZExtValue(count)
    }

    /// The most bytes the slot takes in a frame: its size, and the padding that LLVM may put before it for it to lie
    /// aligned.
    func largestSize(in layout: borrowing LLVMTargetDataRef) -> Int {
        let size = Int(LLVMABISizeOfType(copy layout, LLVMGetAllocatedType(ref)) * count)
        return size + Int(LLVMGetAlignment(ref)) - 1
    }

    /// Replaces the slot by one that grows the stack where the function begins, which shrinks back as the function
    /// returns. The new slot's count is read back through a volatile load, which LLVM can't fold, so it never makes
    /// the slot a fixed one.
    func moveOutsideFrame() {
        // Build in place of the slot.
        let context = LLVMGetTypeContext(LLVMTypeOf(ref))
        let builder = LLVMCreateBuilderInContext(context)!
        defer { LLVMDisposeBuilder(builder) }
        LLVMPositionBuilderBefore(builder, ref)

        // Hide the count from LLVM.
        let int64 = LLVMInt64TypeInContext(context)!
        let countSlot = LLVMBuildAlloca(builder, int64, "")!
        LLVMBuildStore(builder, LLVMConstInt(int64, count, 0), countSlot)
        let hiddenCount = LLVMBuildLoad2(builder, int64, countSlot, "")!
        LLVMSetVolatile(hiddenCount, 1)

        // Allocate the new slot, and have every use of the old one use it.
        let moved = LLVMBuildArrayAlloca(builder, LLVMGetAllocatedType(ref), hiddenCount, "")!
        LLVMSetAlignment(moved, LLVMGetAlignment(ref))
        LLVMReplaceAllUsesWith(ref, moved)
        LLVMInstructionEraseFromParent(ref)
    }
}
