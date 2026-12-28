import LLVM
import Testing
@testable import RayoLLVM

struct StackSafetyTests {
    @Test(arguments: Build.allCases)
    func `every function the program and the runtime define makes its frame safely on the host`(build: Build) throws {
        // `main` calls `answer()`, so the program defines a function of its own beside the runtime's.
        let program = try executable("""
            func main() {
                print(answer())
            }
            func answer() -> Int {
                42
            }
            """)
        let programModule = try ProgramModule(for: build)
        programModule.emit(program)
        let module = try programModule.linkedModule()

        // Windows probes a large frame through `__chkstk` already, and needs an unwind table in every function. Every
        // other host needs the frame probed.
        let defined = module.functions.filter { !$0.isDeclaration }
        #expect(defined.contains { $0.name == ".Y4mainF6answerE" })
        for function in defined {
            #if os(Windows)
            #expect(function.carries(.unwindTable), "\(function.name)")
            #expect(!function.carries(.inlineStackProbes), "\(function.name)")
            #else
            #expect(function.carries(.inlineStackProbes), "\(function.name)")
            #expect(!function.carries(.unwindTable), "\(function.name)")
            #endif
        }
    }

    @Test(arguments: Build.allCases)
    func `a frame larger than a page is touched a page at a time as it is made, in debug and in release`(
        build: Build,
    ) throws {
        // `main` fills an array of 32 MB and prints its last element, so the array stays in its frame.
        let program = try executable("""
            func main() {
                let a: [4000000 of Int] = .init(repeating: 1)
                print(a[3999999])
            }
            """)
        let objectCode = try compile(program, for: build)

        #if os(Windows)
        // Windows probes a frame by a call to `__chkstk`, which touches each of its pages in turn, so the object
        // needs that function from the C runtime.
        #expect(try symbols(["--undefined-only"], in: objectCode).contains("__chkstk"))
        #else
        let disassembly = try llvmTool("llvm-objdump", ["--disassemble"], on: objectCode)
        #expect(disassembly.contains(pageProbe))
        #endif
    }

    @Test(arguments: Build.allCases)
    func `a frame of more than 4 GiB, of values that each fit on the stack, compiles in debug and in release`(
        build: Build,
    ) throws {
        // LLVM warns of a frame of more than 4 GiB, which fails nothing: the frame is made, probed, like any other.
        #expect(try !compile(executable(sixGiBOfSlots), for: build).isEmpty)
    }

    #if arch(arm64)
    @Test(arguments: Build.allCases)
    func `on Windows on arm64, the slots a fixed frame has no room for grow the stack as the function begins`(
        build: Build,
    ) throws {
        // Windows on arm64 can't unwind a fixed frame of 256 MiB or more, so each array goes outside it.
        try withMainForWindows(of: sixGiBOfSlots, in: build) { main in
            #expect(slotsOutsideFrame(of: "[268435455 x i64]", in: main) == 3)
        }
    }

    @Test func `on Windows on arm64, slots that only inlining brings into one frame stay under its limit`() throws {
        // Each function holds an array of 176 MB, which a frame has room for. Once both are inlined in `main`, their
        // arrays would share its frame.
        let source = """
            extern(c) func look(_ p: *Int)
            func main() {
                print(outer(3))
            }
            func outer(_ n: Int) -> Int {
                var a: [22000000 of Int] = .init(repeating: n)
                unsafe look(ptr(to: mutable a[5]))
                return a[UInt(inner(n + 1))]
            }
            func inner(_ n: Int) -> Int {
                var a: [22000000 of Int] = .init(repeating: n)
                unsafe look(ptr(to: mutable a[5]))
                return a[7]
            }
            """
        try withMainForWindows(of: source, in: .release) { main in
            #expect(main.components(separatedBy: "= alloca [22000000 x i64]").count - 1 == 2)
            #expect(slotsOutsideFrame(of: "[22000000 x i64]", in: main) == 1)
        }
    }

    @Test(arguments: Build.allCases)
    func `on Windows on arm64, a function whose slots its frame has room for keeps them all in it`(
        build: Build,
    ) throws {
        let source = """
            extern(c) func look(_ p: *Int)
            func main() {
                var a: [1000000 of Int] = .init(repeating: 1)
                unsafe look(ptr(to: mutable a[5]))
                print(a[7])
            }
            """
        try withMainForWindows(of: source, in: build) { main in
            #expect(main.contains("= alloca [1000000 x i64], align"))
            #expect(slotsOutsideFrame(of: "[1000000 x i64]", in: main) == 0)
        }
    }

    /// Compiles `source` for Windows on arm64 as `build` does, which would end the process at a frame that is too
    /// large, then runs `body` on the LLVM text of its `main`.
    private func withMainForWindows(of source: String, in build: Build, _ body: (String) throws -> Void) throws {
        // Ready the program's module, optimised where the build is.
        let programModule = try ProgramModule(for: build, triple: "aarch64-pc-windows-msvc")
        programModule.emit(try executable(source))
        try LLVMEmitter.ready(
            programModule.emitter.module,
            for: programModule.target,
            exporting: [RuntimeFunction.main.symbol],
        )

        // Compile it, and look at what `main` allocates.
        #expect(try !programModule.target.objectCode(of: programModule.emitter.module).isEmpty)
        try body(function(named: RuntimeFunction.main.symbol, in: programModule.emitter.module).text)
    }

    /// How many slots of `type` the LLVM text `function` makes as the function runs, with a count that LLVM can't see.
    private func slotsOutsideFrame(of type: String, in function: String) -> Int {
        function.components(separatedBy: "= alloca \(type), i64 %").count - 1
    }
    #endif

    /// A `main` with three arrays of 2147483640 bytes, each within the bound on one value, which take about 6 GiB.
    private let sixGiBOfSlots = """
        func main() {
            let a: [268435455 of Int] = .init(repeating: 1)
            let b: [268435455 of Int] = .init(repeating: 2)
            let c: [268435455 of Int] = .init(repeating: 3)
            print(a[268435454])
            print(b[0])
            print(c[0])
        }
        """
}

#if !os(Windows)
#if arch(arm64)
/// The load that probes one page of a frame, at the stack pointer, on arm64.
private let pageProbe = "ldr\txzr, [sp]"
#elseif arch(x86_64)
/// The store that probes one page of a frame, at the stack pointer, on x86-64.
private let pageProbe = "movq\t$0x0, (%rsp)"
#endif
#endif
