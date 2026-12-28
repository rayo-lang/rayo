@testable import LLVM
import Testing

struct TargetMachineTests {
    @Test func `a module configured by the host's machine compiles for the host, laid out little-endian`() throws {
        let machine = try TargetMachine(optimizes: false)
        let bench = Workbench()
        machine.configure(bench.module)

        // Every host rayoc builds on is little-endian, which a data layout says with its leading `e`.
        #expect(bench.module.target == machine.triple)
        #expect(bench.module.dataLayout.hasPrefix("e-"))
        #if arch(arm64)
        #expect(machine.triple.hasPrefix("arm64") || machine.triple.hasPrefix("aarch64"))
        #elseif arch(x86_64)
        #expect(machine.triple.hasPrefix("x86_64"))
        #endif
    }

    @Test func `a machine names the target LLVM resolves its triple to, however the triple spells the processor`()
        throws {
        #if arch(arm64)
        #expect(try TargetMachine(optimizes: false).targetName == "aarch64")
        #expect(try TargetMachine(optimizes: false, triple: "arm64-apple-macosx").targetName == "aarch64")
        #expect(try TargetMachine(optimizes: false, triple: "aarch64-unknown-linux-gnu").targetName == "aarch64")
        #elseif arch(x86_64)
        #expect(try TargetMachine(optimizes: false).targetName == "x86-64")
        #expect(try TargetMachine(optimizes: false, triple: "x86_64-unknown-linux-gnu").targetName == "x86-64")
        #expect(try TargetMachine(optimizes: false, triple: "amd64-unknown-freebsd").targetName == "x86-64")
        #endif
    }

    @Test func `the host's machine compiles for Windows only on Windows`() throws {
        let compilesForWindows = try TargetMachine(optimizes: false).compilesForWindows
        #if os(Windows)
        #expect(compilesForWindows)
        #else
        #expect(!compilesForWindows)
        #endif
    }

    @Test(arguments: [false, true])
    func `the object code of a module names the functions it defines`(optimizes: Bool) throws {
        let machine = try TargetMachine(optimizes: optimizes)
        let bench = Workbench()
        machine.configure(bench.module)
        _ = bench.function(named: "rayo_answer", returning: bench.int64)
        bench.builder.return(bench.int64.constant(42))

        // The module holds no text but its function's name, so the name in the object code is the function's symbol.
        let objectCode = try machine.objectCode(of: bench.module)
        #expect(objectCode.firstRange(of: Array("rayo_answer".utf8)) != nil)
    }

    @Test func `optimising a module inlines a function into its one caller, and drops it`() throws {
        let machine = try TargetMachine(optimizes: true)
        let bench = Workbench()
        machine.configure(bench.module)
        let helper = bench.function(named: "helper", returning: bench.int64)
        bench.builder.return(bench.int64.constant(42))
        helper.setLinkage(.internal)
        _ = bench.function(named: "answer", returning: bench.int64)
        let called = bench.builder.call(helper, [])
        bench.builder.return(try #require(called))

        try machine.optimize(bench.module)
        #expect(bench.module.functions.map(\.name) == ["answer"])
        #expect(bench.module.text.contains("ret i64 42"))
    }

    #if arch(arm64)
    @Test func `only a machine for Windows on arm64 limits a function's fixed frame, to under 256 MiB`() throws {
        #expect(try TargetMachine(optimizes: false, triple: "aarch64-pc-windows-msvc").largestFrame == (1 << 28) - 1)
        #expect(try TargetMachine(optimizes: false, triple: "aarch64-unknown-linux-gnu").largestFrame == nil)
        #expect(try TargetMachine(optimizes: false, triple: "arm64-apple-macosx").largestFrame == nil)
    }

    @Test(arguments: [false, true])
    func `on Windows on arm64, slots that one frame can't hold together leave it, optimised or not`(
        optimizes: Bool,
    ) throws {
        // Two slots of 200 MiB and a small one, which another function sees.
        let machine = try TargetMachine(optimizes: optimizes, triple: "aarch64-pc-windows-msvc")
        let bench = Workbench()
        machine.configure(bench.module)
        let seesPointer = bench.context.functionType(
            returning: bench.context.voidType,
            taking: [bench.context.pointerType],
        )
        let look = bench.module.addFunction(named: "look", type: seesPointer)
        _ = bench.function(named: "framed", returning: bench.context.voidType)
        for count: UInt64 in [25 << 20, 25 << 20, 2] {
            let type = bench.context.typeMaker.arrayType(of: bench.int64, count: count)
            _ = bench.builder.call(look, [bench.builder.allocate(type, alignment: 16)])
        }
        bench.builder.returnVoid()
        if optimizes {
            try machine.optimize(bench.module)
        }

        // The first slot and the small one fit. In the frame, the second would end the process inside LLVM.
        #expect(try !machine.objectCode(of: bench.module).isEmpty)
        let text = bench.module.text
        #expect(text.contains("alloca [26214400 x i64], align 16"))
        #expect(text.contains("alloca [26214400 x i64], i64 %"))
        #expect(text.contains("alloca [2 x i64], align 16"))
    }

    // An array of 8,193 integers takes just over 64 KiB.
    @Test(arguments: [
        ("aarch64-pc-windows-msvc", 8_193, false),
        ("aarch64-pc-windows-msvc", 8_000, true),
        ("arm64-apple-macosx", 8_193, true),
    ])
    func `a function keeps a frame of its own where its slots are large and the machine limits frames`(
        triple: String,
        count: UInt64,
        isInlined: Bool,
    ) throws {
        // `framed` lends a slot to code elsewhere, and only `answer` calls it.
        let machine = try TargetMachine(optimizes: true, triple: triple)
        let bench = Workbench()
        machine.configure(bench.module)
        let seesPointer = bench.context.functionType(
            returning: bench.context.voidType,
            taking: [bench.context.pointerType],
        )
        let look = bench.module.addFunction(named: "look", type: seesPointer)
        let framed = bench.function(named: "framed", returning: bench.context.voidType)
        framed.setLinkage(.internal)
        let type = bench.context.typeMaker.arrayType(of: bench.int64, count: count)
        _ = bench.builder.call(look, [bench.builder.allocate(type, alignment: 8)])
        bench.builder.returnVoid()
        _ = bench.function(named: "answer", returning: bench.context.voidType)
        _ = bench.builder.call(framed, [])
        bench.builder.returnVoid()

        // Inlined, `framed` has no more calls, and goes.
        try machine.optimize(bench.module)
        #expect(bench.module.functions.map(\.name).contains("framed") == !isInlined)
    }
    #endif

    @Test func `the host's machine has 8-byte pointers, and one for an ILP32 triple of its processor 4-byte ones`()
        throws {
        #expect(try TargetMachine(optimizes: false).pointerSize == 8)
        #expect(try TargetMachine(optimizes: false, triple: ilp32Triple).pointerSize == 4)
    }
}

/// A triple of the host's processor whose pointers take 4 bytes, which the host's own LLVM target compiles for.
#if arch(arm64)
private let ilp32Triple = "arm64_32-apple-watchos"
#else
private let ilp32Triple = "x86_64-unknown-linux-gnux32"
#endif
