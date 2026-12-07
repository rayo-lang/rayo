import LLVM
import RayoCheckedProgram
import RayoIR
@testable import RayoLLVM
import Testing

/// A program whose `main` calls `callee` with `arguments`, discarding its result, after which the text declares
/// `declarations`.
private func calling(_ callee: String, _ arguments: String, declaring declarations: String) -> String {
    """
    main "main.main()"
    func "main.main()"() -> Void {
    bb0:
      _ = call "main.\(callee)"(\(arguments)) @1:1-1:2
      return
    }
    \(declarations)
    """
}

@Suite("Calling a C function")
struct CFunctionTests {
    @Test func `a C function is declared by its C name, in the target's C calling convention`() throws {
        let declaration = "extern(c, \"abs\") func \"main.abs(_: Int32)\"(_: Int32) -> Int32"
        let text = calling("abs(_: Int32)", "Int32 -7", declaring: declaration)
        try withEmitted(try executable(text)) { module in
            // LLVM IR names no calling convention for a function in C's, which LLVM passes values in as the module's
            // target says.
            let declared = try function(named: "abs", in: module)
            #expect(declared.text == "declare i32 @abs(i32)\n")
            #expect(module.function(named: "main.abs(_: Int32)") == nil)
        }
    }

    @Test func `the caller extends an integer or a Bool narrower than C's 'int', as C takes it`() throws {
        let name = "f(_: Int8, _: UInt16, _: Bool, _: Int64, _: *Int)"
        let text = """
            main "main.main()"
            func "main.main()"() -> Void {
              var %0 x: Int @1:1-1:2
              temp %1: *Int
            bb0:
              %0 @1:1-1:2 = operand 1 @1:1-1:2
              begin a0 read %0 @1:1-1:2 addressed
              %1 @1:1-1:2 = call builtin ptr(to: &Int)(a0) @1:1-1:2
              end a0
              _ = call "main.\(name)"(Int8 -1, UInt16 2, true, Int64 3, read %1 @1:1-1:2) @1:1-1:2
              return
            }
            extern(c, "f") func "main.\(name)"(_: Int8, _: UInt16, _: Bool, _: Int64, _: *Int) -> Int8
            """
        try withEmitted(try executable(text)) { module in
            let declared = try function(named: "f", in: module)
            #expect(declared.text == "declare i8 @f(i8 signext, i16 zeroext, i1 zeroext, i64, ptr)\n")
            let main = try function(named: "rayo.main", in: module)
            #expect(main.text.contains("call i8 @f(i8 signext -1, i16 zeroext 2, i1 zeroext true, i64 3, ptr "))
        }
    }

    @Test(arguments: Build.allCases)
    func `a call of a C function from the C library runs it, and takes its result`(build: Build) throws {
        let text = """
            main "main.main()"
            func "main.main()"() -> Void {
              temp %0: Int32
              temp %1: Int
            bb0:
              %0 @1:1-1:2 = call "main.abs(_: Int32)"(Int32 -7) @1:1-1:2
              %1 @1:1-1:2 = call builtin "Int(_: Int32)"(read %0 @1:1-1:2) @1:1-1:2
              \(printInt("%1"))
              return
            }
            extern(c, "abs") func "main.abs(_: Int32)"(_: Int32) -> Int32
            """
        #expect(try run(text, in: build) == .init(printed: "7\n"))
    }

    @Test(arguments: Build.allCases)
    func `a C function takes and returns a Bool as C's 'bool'`(build: Build) throws {
        // `rayo_test_negated` is the test's C function that returns the negation of the `bool` it takes.
        let text = """
            main "main.main()"
            func "main.main()"() -> Void {
              temp %0: Bool
              temp %1: Bool
            bb0:
              %0 @1:1-1:2 = call "main.rayo_test_negated(_: Bool)"(true) @1:1-1:2
              \(printBool("%0"))
              %1 @1:1-1:2 = call "main.rayo_test_negated(_: Bool)"(false) @1:1-1:2
              \(printBool("%1"))
              return
            }
            extern(c, "rayo_test_negated") func "main.rayo_test_negated(_: Bool)"(_: Bool) -> Bool
            """
        #expect(try run(text, in: build) == .init(printed: "false\ntrue\n"))
    }

    @Test(arguments: Build.allCases)
    func `two modules' C functions of one symbol and the same types are one LLVM function, which both call`(
        build: Build,
    ) throws {
        // `abs` is declared by two modules, under a name of each's own.
        let text = """
            main "main.main()"
            func "main.main()"() -> Void {
              temp %0: Int32
              temp %1: Int32
              temp %2: Int
            bb0:
              %0 @1:1-1:2 = call "main.abs(_: Int32)"(Int32 -7) @1:1-1:2
              %1 @1:1-1:2 = call "std.magnitude(_: Int32)"(Int32 -5) @1:1-1:2
              %2 @1:1-1:2 = call builtin "Int(_: Int32)"(read %1 @1:1-1:2) @1:1-1:2
              \(printInt("%2"))
              return
            }
            extern(c, "abs") func "main.abs(_: Int32)"(_: Int32) -> Int32
            extern(c, "abs") func "std.magnitude(_: Int32)"(_: Int32) -> Int32
            """
        try withEmitted(try executable(text)) { module in
            #expect(module.functions.filter { $0.name.hasPrefix("abs") }.map(\.name) == ["abs"])
            let main = try function(named: RuntimeFunction.main.symbol, in: module)
            #expect(main.text.contains("call i32 @abs(i32 -7)"))
            #expect(main.text.contains("call i32 @abs(i32 -5)"))
        }
        #expect(try run(text, in: build) == .init(printed: "5\n"))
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
    private func cFunctionDeclaration(on targetName: String) throws -> String {
        let parameters = "_: Int8, _: UInt16, _: Int32, _: UInt32, _: Int64, _: Bool"
        let text = "extern(c, \"f\") func \"main.f(\(parameters))\"(\(parameters)) -> Void"
        let program = try IRParser.program(from: text)
        if let violation = IRVerifier.verify(program, from: .ownership) { throw violation }
        let declaration = program.functions[FunctionID(index: 0)]

        let context = Context()
        let module = context.makeModule(named: "main.rayo")
        let lowering = SignatureLowering(types: LLVMTypes(program.types, in: context))
        let argumentExtension = CArgumentExtension(targetName: targetName)
        let signature = lowering.lowerC(
            declaration.parameters, returning: declaration.result, on: argumentExtension, in: context,
        )
        module.addFunction(named: "f", type: signature.type, parameterAttributes: signature.parameterAttributes)
        return try function(named: "f", in: module).text
    }
}
