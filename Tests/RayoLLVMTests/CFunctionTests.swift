import LLVM
import RayoCheckedModule
import RayoIR
@testable import RayoLLVM
import Testing

@Suite("Calling a C function")
struct CFunctionTests {
    @Test func `a C function is declared by its C name, in the target's C calling convention`() throws {
        let source = """
            extern(c) func abs(_ x: Int32) -> Int32
            func main() {
                _ = unsafe abs(-7)
            }
            """
        try withEmitted(try executable(source)) { module in
            // LLVM IR names no calling convention for a function in C's, which LLVM passes values in as the module's
            // target says.
            let declared = try function(named: "abs", in: module)
            #expect(declared.text == "declare i32 @abs(i32)\n")
            #expect(module.function(named: "main.abs(_: Int32)") == nil)
        }
    }

    @Test func `a C function named by a keyword is declared by the word alone`() throws {
        let source = """
            extern(c) func `alloc`(_ size: UInt) -> *UInt8
            func main() {
                _ = unsafe `alloc`(1)
            }
            """
        try withEmitted(try executable(source)) { module in
            let declared = try function(named: "alloc", in: module)
            #expect(declared.text == "declare ptr @alloc(i64)\n")
        }
    }

    @Test func `the caller extends an integer or a Bool narrower than C's 'int', as C takes it`() throws {
        let source = """
            extern(c) func f(_ a: Int8, _ b: UInt16, _ c: Bool, _ d: Int64, _ e: *Int) -> Int8
            func main() {
                let x = 1
                _ = unsafe f(-1, 2, true, 3, ptr(to: x))
            }
            """
        try withEmitted(try executable(source)) { module in
            let declared = try function(named: "f", in: module)
            #expect(declared.text == "declare i8 @f(i8 signext, i16 zeroext, i1 zeroext, i64, ptr)\n")
            let main = try function(named: "rayo.main", in: module)
            #expect(main.text.contains("call i8 @f(i8 signext -1, i16 zeroext 2, i1 zeroext true, i64 3, ptr "))
        }
    }

    @Test(arguments: Build.allCases)
    func `a call of a C function from the C library runs it, and takes its result`(build: Build) throws {
        let source = """
            extern(c) func abs(_ x: Int32) -> Int32
            func main() {
                print(Int(unsafe abs(-7)))
            }
            """
        #expect(try run(source, in: build) == .init(printed: "7\n"))
    }

    @Test(arguments: Build.allCases)
    func `a C function takes and returns a Bool as C's 'bool'`(build: Build) throws {
        // `rayo_test_negated` is the test's C function that returns the negation of the `bool` it takes.
        let source = """
            extern(c) func rayo_test_negated(_ value: Bool) -> Bool
            func main() {
                print(unsafe rayo_test_negated(true))
                print(unsafe rayo_test_negated(false))
            }
            """
        #expect(try run(source, in: build) == .init(printed: "false\ntrue\n"))
    }

    @Test(arguments: Build.allCases)
    func `two modules' C functions of one symbol and the same types are one LLVM function, which both call`(
        build: Build,
    ) throws {
        // `abs` is declared by the program, and by std, whose `magnitude` calls its own.
        let source = """
            extern(c) func abs(_ x: Int32) -> Int32
            func main() {
                _ = unsafe abs(-7)
                print(Int(magnitude(-5)))
            }
            """
        let prelude = """
            extern(c) func abs(_ x: Int32) -> Int32
            func magnitude(_ x: Int32) -> Int32 {
                unsafe abs(x)
            }
            """
        let program = try executable(source, preludeAdding: prelude)
        try withEmitted(program) { module in
            #expect(module.functions.filter { $0.name.hasPrefix("abs") }.map(\.name) == ["abs"])
            let main = try function(named: RuntimeFunction.main.symbol, in: module)
            #expect(main.text.contains("call i32 @abs(i32 -7)"))
            let magnitude = try function(named: "std.magnitude(_: Int32)", in: module)
            #expect(magnitude.text.contains("call i32 @abs(i32 "))
        }
        #expect(try run(program, in: build) == .init(printed: "5\n"))
    }
}

@Suite("Passing an integer to C as the target's C calling convention has it")
struct CArgumentExtensionTests {
    // Each target's C calling convention as clang lowers it, under the name LLVM gives the target. Some 64-bit
    // targets also extend a 32-bit integer, by its sign or as its signedness says.
    @Test(arguments: [
        ("x86-64", "i8 signext, i16 zeroext, i32, i32, i64, i1 zeroext"),
        ("aarch64", "i8 signext, i16 zeroext, i32, i32, i64, i1 zeroext"),
        ("x86", "i8 signext, i16 zeroext, i32, i32, i64, i1 zeroext"),
        ("riscv32", "i8 signext, i16 zeroext, i32, i32, i64, i1 zeroext"),
        ("riscv64", "i8 signext, i16 zeroext, i32 signext, i32 signext, i64, i1 zeroext"),
        ("riscv64be", "i8 signext, i16 zeroext, i32 signext, i32 signext, i64, i1 zeroext"),
        ("mips64", "i8 signext, i16 zeroext, i32 signext, i32 signext, i64, i1 zeroext"),
        ("mips64el", "i8 signext, i16 zeroext, i32 signext, i32 signext, i64, i1 zeroext"),
        ("loongarch64", "i8 signext, i16 zeroext, i32 signext, i32 signext, i64, i1 zeroext"),
        ("ppc64", "i8 signext, i16 zeroext, i32 signext, i32 zeroext, i64, i1 zeroext"),
        ("ppc64le", "i8 signext, i16 zeroext, i32 signext, i32 zeroext, i64, i1 zeroext"),
        ("systemz", "i8 signext, i16 zeroext, i32 signext, i32 zeroext, i64, i1 zeroext"),
        ("sparcv9", "i8 signext, i16 zeroext, i32 signext, i32 zeroext, i64, i1 zeroext"),
        ("avr", "i8 signext, i16, i32, i32, i64, i1 zeroext"),
        ("msp430", "i8 signext, i16, i32, i32, i64, i1 zeroext"),
    ])
    func `the caller extends an argument as the target's C calling convention has it`(
        targetName: String, parameters: String,
    ) throws {
        #expect(try cFunctionDeclaration(on: targetName) == "declare void @f(\(parameters))\n")
    }

    @Test func `the host's machine passes a 32-bit integer to C as it is`() throws {
        let hostName = try TargetMachine(optimizes: false).targetName
        #expect(["x86-64", "aarch64"].contains(hostName))
        #expect(try cFunctionDeclaration(on: hostName)
            == "declare void @f(i8 signext, i16 zeroext, i32, i32, i64, i1 zeroext)\n")
    }

    /// The declaration, as LLVM IR writes it, of a C function `f` that takes an Int8, a UInt16, an Int32, a UInt32, an
    /// Int64 and a Bool, and returns nothing, as `targetName`'s C calling convention passes them.
    private func cFunctionDeclaration(on targetName: borrowing String) throws -> String {
        // Find `f` in a program that calls it, so checking keeps it.
        let program = try executable("""
            extern(c) func f(_ a: Int8, _ b: UInt16, _ c: Int32, _ d: UInt32, _ e: Int64, _ g: Bool)
            func main() {
                unsafe f(1, 2, 3, 4, 5, true)
            }
            """).ir
        let f = try functionID(named: "main.f(_: Int8, _: UInt16, _: Int32, _: UInt32, _: Int64, _: Bool)", in: program)
        let declaration = program.functions[f]

        // Declare it in an empty module with the signature the convention gives it.
        let context = Context()
        let module = context.makeModule(named: "main.rayo")
        let lowering = SignatureLowering(types: LLVMTypes(program.types, in: context))
        let argumentExtension = CArgumentExtension(targetName: targetName)
        let signature = lowering.lowerC(
            declaration.parameters,
            returning: declaration.result,
            on: argumentExtension,
            in: context,
        )
        module.addFunction(named: "f", type: signature.type, parameterAttributes: signature.parameterAttributes)
        return try function(named: "f", in: module).text
    }
}
