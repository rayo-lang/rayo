import LLVM
import RayoIR
@testable import RayoLLVM
import Testing

/// A program whose `main` calls `callee` with `arguments`, discarding its result, after which the text declares
/// `declarations`.
private func calling(_ callee: String, _ arguments: String, declaring declarations: String) -> String {
    """
    main "main()"
    func "main()"() -> Void {
    bb0:
      _ = call "\(callee)"(\(arguments)) @1:1-1:2
      return
    }
    \(declarations)
    """
}

@Suite("Calling a C function")
struct CFunctionTests {
    @Test func `a C function is declared by its C name, in the target's C calling convention`() throws {
        let declaration = "extern(c) func \"abs(_: Int32)\"(_: Int32) -> Int32"
        let text = calling("abs(_: Int32)", "Int32 -7", declaring: declaration)
        try withEmitted(try executable(text)) { module in
            // LLVM IR names no calling convention for a function in C's, which LLVM passes values in as the module's
            // target says.
            let declared = try function(named: "abs", in: module)
            #expect(declared.text == "declare i32 @abs(i32)\n")
            #expect(module.function(named: "abs(_: Int32)") == nil)
        }
    }

    @Test func `the caller extends an integer or a Bool narrower than C's 'int', as C takes it`() throws {
        let name = "f(_: Int8, _: UInt16, _: Bool, _: Int64, _: *Int)"
        let text = """
            main "main()"
            func "main()"() -> Void {
              var %0 x: Int @1:1-1:2
              temp %1: *Int
            bb0:
              %0 @1:1-1:2 = operand 1 @1:1-1:2
              begin a0 read %0 @1:1-1:2 addressed
              %1 @1:1-1:2 = call builtin ptr(to: &Int)(a0) @1:1-1:2
              end a0
              _ = call "\(name)"(Int8 -1, UInt16 2, true, Int64 3, read %1 @1:1-1:2) @1:1-1:2
              return
            }
            extern(c) func "\(name)"(_: Int8, _: UInt16, _: Bool, _: Int64, _: *Int) -> Int8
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
            main "main()"
            func "main()"() -> Void {
              temp %0: Int32
              temp %1: Int
            bb0:
              %0 @1:1-1:2 = call "abs(_: Int32)"(Int32 -7) @1:1-1:2
              %1 @1:1-1:2 = call builtin "Int(_: Int32)"(read %0 @1:1-1:2) @1:1-1:2
              \(printInt("%1", through: 1))
              return
            }
            extern(c) func "abs(_: Int32)"(_: Int32) -> Int32
            """
        #expect(try run(text, in: build) == .init(printed: "7\n"))
    }

    @Test(arguments: Build.allCases)
    func `a C function takes and returns a Bool as C's 'bool'`(build: Build) throws {
        // `rayo_test_negated` is the test's C function that returns the negation of the `bool` it takes.
        let text = """
            main "main()"
            func "main()"() -> Void {
              temp %0: Bool
              temp %1: Bool
            bb0:
              %0 @1:1-1:2 = call "rayo_test_negated(_: Bool)"(true) @1:1-1:2
              \(printBool("%0", through: 0))
              %1 @1:1-1:2 = call "rayo_test_negated(_: Bool)"(false) @1:1-1:2
              \(printBool("%1", through: 1))
              return
            }
            extern(c) func "rayo_test_negated(_: Bool)"(_: Bool) -> Bool
            """
        #expect(try run(text, in: build) == .init(printed: "false\ntrue\n"))
    }
}
