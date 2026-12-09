import RayoCheckedProgram
import RayoIR
import RayoLoweringTestSupport
import RayoSemaTestSupport
import Testing

/// IR that no lowering of a checked program makes, and what the verifier says is wrong with it.
struct IllTypedIR: CustomTestStringConvertible, Sendable {
    let testDescription: String
    /// The IR, as text.
    let text: String
    /// The name of the function the violation is in.
    let function: String
    let message: String
}

@Suite("IR that breaks its types")
struct IllTypedIRTests {
    @Test(arguments: illTypedIR)
    func `is a violation that names its function and says what is wrong`(ir: IllTypedIR) throws {
        let program = try IRParser.program(from: ir.text)
        #expect(IRVerifier.verify(program, from: .lowering) == IRViolation(function: ir.function, message: ir.message))
    }

    @Test func `IR that keeps its types has no violation`() throws {
        let program = try lowered("""
            struct Pair(var count: Int, var flag: Bool)
            func twice(_ n: Int) -> Int { n * 2 }
            func main() {
                var pair = Pair(count: -twice(3) % 4, flag: !(1 < 2))
                pair.count += 1
                if pair.flag == false && pair.count != 0 { print(pair.count / 2) }
                while pair.count >= 0 { pair.count -= 1 }
                print(pair.flag)
            }
            """, seeing: standInPrelude)
        #expect(IRVerifier.verify(program, from: .lowering) == nil)
    }

    @Test func `two C functions of one symbol and the same types, one C function to C, have no violation`() throws {
        let text = main("bb0:\n  return", after: """
            extern(c, "f") func "main.f(_: Int32)"(_: Int32) -> Bool
            extern(c, "f") func "std.g(_: Int32)"(_: Int32) -> Bool
            """)
        #expect(IRVerifier.verify(try IRParser.program(from: text), from: .lowering) == nil)
    }

    @Test func `a comparison of two pointers to one type has no violation`() throws {
        let text = computing("notEqual read %0 @1:1-1:2, read %1 @1:1-1:2", on: ["*Int", "*Int"], into: "Bool")
        #expect(IRVerifier.verify(try IRParser.program(from: text), from: .lowering) == nil)
    }

    // A constant has no place to begin an access to.
    @Test func `a constant passed to a borrowed parameter has no violation`() throws {
        let program = try IRParser.program(from: passing("", "1", to: "&Int"))
        #expect(IRVerifier.verify(program, from: .lowering) == nil)
    }

    @Test func `a retirement of a parameter, whose place the call keeps until it returns, is a violation`() throws {
        let program = try IRParser.program(from: main("bb0:\n  return", after: """
            func "main.f(_: &Int)"(_: &Int) -> Void {
              param %0 n: &Int @1:1-1:2
            bb0:
              retire %0
              return
            }
            """))
        // Only the ownership stage writes a retirement, so only its IR can retire a parameter.
        let message = "the IR retires the parameter %0 in its function's body"
        let violation = IRViolation(function: "main.f(_: &Int)", message: message)
        #expect(IRVerifier.verify(program, from: .ownership) == violation)
    }

    @Test func `a primary initializer with a body, or that makes another type than its struct, is a violation`()
        throws {
        let text = main("bb0:\n  return", after: "init \"main.Pair(count: Int)\"(count: Int) -> Pair")
        let program = try IRParser.program(from: text)
        let initializer = FunctionID(index: 1)
        let pair = StructID(index: 0, name: "Pair")

        var withBody = program
        withBody.bodies[initializer] = program.bodies[FunctionID(index: 0)]
        let hasBody = "the IR gives the primary initializer of 'Pair' a body"
        let hasBodyViolation = IRViolation(function: "main.Pair(count: Int)", message: hasBody)
        #expect(IRVerifier.verify(withBody, from: .lowering) == hasBodyViolation)

        var functions = FunctionTable()
        _ = functions.declare(program.functions[FunctionID(index: 0)])
        let parameters = program.functions[initializer].parameters
        _ = functions.declare(FunctionDeclaration(name: "Pair(count: Int)", module: .program, parameters: parameters,
                                                  result: .bool, kind: .primaryInitializer(pair)))
        var makingBool = program
        makingBool.functions = functions
        let makesBool = "the IR's primary initializer of 'Pair' makes Bool, where it makes Pair"
        let makesBoolViolation = IRViolation(function: "main.Pair(count: Int)", message: makesBool)
        #expect(IRVerifier.verify(makingBool, from: .lowering) == makesBoolViolation)
    }

    @Test func `a C function with a body, or that a run starts at, is a violation`() throws {
        let text = main("bb0:\n  return", after: "extern(c, \"f\") func \"main.f()\"() -> Void")
        let program = try IRParser.program(from: text)
        let cFunction = FunctionID(index: 1)
        #expect(IRVerifier.verify(program, from: .lowering) == nil)

        var withBody = program
        withBody.bodies[cFunction] = program.bodies[FunctionID(index: 0)]
        let hasBody = IRViolation(function: "main.f()", message: "the IR gives the C function 'main.f()' a body")
        #expect(IRVerifier.verify(withBody, from: .lowering) == hasBody)

        var startingRun = program
        startingRun.main = cFunction
        let startsRun = IRViolation(function: "main.f()", message: "the IR starts a run at the C function 'main.f()'")
        #expect(IRVerifier.verify(startingRun, from: .lowering) == startsRun)
    }

    @Test func `an array of elements of another type than it names is a violation`() throws {
        let program = try IRParser.program(from: computing(
            "array of Int(read %0 @1:1-1:2, read %1 @1:1-1:2)", on: ["Int", "Bool"], into: "[2 of Int]",
        ))
        let message = "the IR makes an array of Int from an element of type Bool"
        #expect(IRVerifier.verify(program, from: .lowering) == IRViolation(function: "main.main()", message: message))
    }

    @Test func `an array is of its element type, and of as many elements as it is made from`() throws {
        let program = try IRParser.program(from: computing("array of Int(1, 2)", on: [], into: "[3 of Int]"))
        let message = "the IR stores a value of type [2 of Int] in a place of type [3 of Int]"
        #expect(IRVerifier.verify(program, from: .lowering) == IRViolation(function: "main.main()", message: message))
    }

    @Test func `a filled array is of its value's type, and of as many elements as it says`() throws {
        let filling = computing("fill 2 of read %0 @1:1-1:2", on: ["Bool"], into: "[2 of Int]")
        let program = try IRParser.program(from: filling)
        let message = "the IR stores a value of type [2 of Bool] in a place of type [2 of Int]"
        #expect(IRVerifier.verify(program, from: .lowering) == IRViolation(function: "main.main()", message: message))
    }

    @Test func `a wrapping operator is named as one`() throws {
        let program = try IRParser.program(from: main("""
              temp %0: Bool
              temp %1: Int
              temp %2: Int
            bb0:
              %2 @1:1-1:2 = add wrapping read %0 @1:1-1:2, read %1 @1:1-1:2 @1:1-1:2
              return
            """))
        let message = "the IR gives 'wrapping +' an operand of type Bool, where it takes an integer"
        #expect(IRVerifier.verify(program, from: .lowering) == IRViolation(function: "main.main()", message: message))
    }
}

/// A program that declares `Pair`, a struct of one Int `count`, and whose `main` holds `body`'s locals and blocks.
private func main(_ body: String, after functions: String = "") -> String {
    """
    struct Pair {
      var count: Int
    }
    main "main.main()"
    func "main.main()"() -> Void {
    \(body)
    }
    \(functions)
    """
}

/// A program whose `main` holds temporaries of `operands`, and then of `result`, and computes `value` into the last.
private func computing(_ value: String, on operands: [String], into result: String) -> String {
    let locals = (operands + [result]).enumerated().map { "  temp %\($0): \($1)" }.joined(separator: "\n")
    return main("\(locals)\nbb0:\n  %\(operands.count) @1:1-1:2 = \(value) @1:1-1:2\n  return")
}

/// A program whose `main` assigns its Int local `%0`, runs `begin`, where it isn't empty, and then passes `argument` to
/// `f`, whose one parameter is `parameter`, its convention and type, and which returns a value of `result`.
private func passing(_ begin: String, _ argument: String, to parameter: String, returning result: String = "Void")
    -> String {
    let begun = begin.isEmpty ? "" : "\n  \(begin)"
    let body = """
          var %0 x: Int @1:1-1:2
        bb0:
          %0 @1:1-1:2 = operand 1 @1:1-1:2\(begun)
          _ = call "main.f(_: \(parameter))"(\(argument)) @1:1-1:2
          return
        """
    return main(body, after: "func \"main.f(_: \(parameter))\"(_: \(parameter)) -> \(result)")
}

/// A program whose `main` assigns its Int local `%0`, runs `begin`, where it isn't empty, and then passes `argument` to
/// the `ptr(to:)` that is lent an Int by `lent`, `&` or `mutable &`.
private func addressing(_ begin: String, _ argument: String, lent: String) -> String {
    let begun = begin.isEmpty ? "" : "\n  \(begin)"
    return main("""
          var %0 x: Int @1:1-1:2
          temp %1: *Int
        bb0:
          %0 @1:1-1:2 = operand 1 @1:1-1:2\(begun)
          %1 @1:1-1:2 = call builtin ptr(to: \(lent)Int)(\(argument)) @1:1-1:2
          return
        """)
}

private let illTypedIR = [
    IllTypedIR(
        testDescription: "a C function that borrows its argument",
        text: main("bb0:\n  return", after: "extern(c, \"f\") func \"main.f(_: &Int)\"(_: &Int) -> Void"),
        function: "main.f(_: &Int)",
        message: "the IR's C function 'main.f(_: &Int)' takes &Int, where C takes and returns integers, Bools "
            + "and pointers",
    ),
    IllTypedIR(
        testDescription: "a C function that takes a struct",
        text: main("bb0:\n  return", after: "extern(c, \"f\") func \"main.f(_: Pair)\"(_: Pair) -> Void"),
        function: "main.f(_: Pair)",
        message: "the IR's C function 'main.f(_: Pair)' takes Pair, where C takes and returns integers, Bools "
            + "and pointers",
    ),
    IllTypedIR(
        testDescription: "a second C function of a symbol, with other types",
        text: main("bb0:\n  return", after: """
            extern(c, "f") func "main.f()"() -> Void
            extern(c, "f") func "std.g(_: Int)"(_: Int) -> Void
            """),
        function: "std.g(_: Int)",
        message: "the IR declares the C function 'std.g(_: Int)' by the symbol 'f', which the C function 'main.f()' "
            + "declares with other types",
    ),
    IllTypedIR(
        testDescription: "a C function that returns an array",
        text: main("bb0:\n  return", after: "extern(c, \"f\") func \"main.f()\"() -> [2 of Int]"),
        function: "main.f()",
        message: "the IR's C function 'main.f()' returns [2 of Int], where C takes and returns integers, Bools "
            + "and pointers",
    ),
    IllTypedIR(
        testDescription: "an operator given an operand of a type it doesn't take",
        text: computing("add checked read %0 @1:1-1:2, read %1 @1:1-1:2", on: ["Bool", "Int"], into: "Int"),
        function: "main.main()",
        message: "the IR gives '+' an operand of type Bool, where it takes an integer",
    ),
    IllTypedIR(
        testDescription: "a division by a Bool",
        text: computing("divide checked read %0 @1:1-1:2, read %1 @1:1-1:2", on: ["Int", "Bool"], into: "Int"),
        function: "main.main()",
        message: "the IR gives '/' an operand of type Bool, where it takes Int",
    ),
    IllTypedIR(
        testDescription: "a remainder of a Bool",
        text: computing("remainder read %0 @1:1-1:2, read %1 @1:1-1:2", on: ["Bool", "Int"], into: "Int"),
        function: "main.main()",
        message: "the IR gives '%' an operand of type Bool, where it takes an integer",
    ),
    IllTypedIR(
        testDescription: "negation of a Bool",
        text: computing("negate checked read %0 @1:1-1:2", on: ["Bool"], into: "Int"),
        function: "main.main()",
        message: "the IR gives '-' an operand of type Bool, where it takes an integer",
    ),
    IllTypedIR(
        testDescription: "'!' of an Int",
        text: computing("not read %0 @1:1-1:2", on: ["Int"], into: "Bool"),
        function: "main.main()",
        message: "the IR gives '!' an operand of type Int, where it takes Bool",
    ),
    IllTypedIR(
        testDescription: "a comparison of a Bool with an Int",
        text: computing("equal read %0 @1:1-1:2, read %1 @1:1-1:2", on: ["Bool", "Int"], into: "Bool"),
        function: "main.main()",
        message: "the IR gives '==' an operand of type Int, where it takes Bool",
    ),
    IllTypedIR(
        testDescription: "a comparison of an Int with a Bool",
        text: computing("less read %0 @1:1-1:2, read %1 @1:1-1:2", on: ["Int", "Bool"], into: "Bool"),
        function: "main.main()",
        message: "the IR gives '<' an operand of type Bool, where it takes Int",
    ),
    IllTypedIR(
        testDescription: "an ordering of two Bools",
        text: computing("less read %0 @1:1-1:2, read %1 @1:1-1:2", on: ["Bool", "Bool"], into: "Bool"),
        function: "main.main()",
        message: "the IR gives '<' an operand of type Bool, where it takes an integer",
    ),
    IllTypedIR(
        testDescription: "an ordering of two pointers",
        text: computing("less read %0 @1:1-1:2, read %1 @1:1-1:2", on: ["*Int", "*Int"], into: "Bool"),
        function: "main.main()",
        message: "the IR gives '<' an operand of type *Int, where it takes an integer",
    ),
    IllTypedIR(
        testDescription: "a comparison of pointers to two types",
        text: computing("equal read %0 @1:1-1:2, read %1 @1:1-1:2", on: ["*Int", "*Bool"], into: "Bool"),
        function: "main.main()",
        message: "the IR gives '==' an operand of type *Bool, where it takes *Int",
    ),
    IllTypedIR(
        testDescription: "a comparison of two structs",
        text: computing("equal read %0 @1:1-1:2, read %1 @1:1-1:2", on: ["Pair", "Pair"], into: "Bool"),
        function: "main.main()",
        message: "the IR gives '==' an operand of type Pair, where it takes a scalar or a pointer",
    ),
    IllTypedIR(
        testDescription: "a branch on an Int",
        text: main("""
              temp %0: Int
            bb0:
              branch read %0 @1:1-1:2, bb1, bb1
            bb1:
              return
            """),
        function: "main.main()",
        message: "the IR branches on a value of type Int, where it takes Bool",
    ),
    IllTypedIR(
        testDescription: "a store of an Int in a Bool",
        text: computing("operand read %0 @1:1-1:2", on: ["Int"], into: "Bool"),
        function: "main.main()",
        message: "the IR stores a value of type Int in a place of type Bool",
    ),
    IllTypedIR(
        testDescription: "a store of a Bool in an Int field",
        text: main("""
              temp %0: Bool
              temp %1: Pair
            bb0:
              %1.0 @1:1-1:2 = operand read %0 @1:1-1:2 @1:1-1:2
              return
            """),
        function: "main.main()",
        message: "the IR stores a value of type Bool in a place of type Int",
    ),
    IllTypedIR(
        testDescription: "a store in a field of an Int",
        text: main("""
              temp %0: Int
              temp %1: Int
            bb0:
              %1.0 @1:1-1:2 = operand read %0 @1:1-1:2 @1:1-1:2
              return
            """),
        function: "main.main()",
        message: "the IR names field 0 of a value of type Int",
    ),
    IllTypedIR(
        testDescription: "a call given an argument of a type its function doesn't take",
        text: main("""
              temp %0: Bool
            bb0:
              _ = call builtin "Int(_: UInt)"(read %0 @1:1-1:2) @1:1-1:2
              return
            """),
        function: "main.main()",
        message: "the IR passes 'Int(_: UInt)' an argument of type Bool, where it takes UInt",
    ),
    IllTypedIR(
        testDescription: "a call given an access to a place of a type its function doesn't take",
        text: main("""
              temp %0: Bool
            bb0:
              begin a0 read %0 @1:1-1:2
              _ = call builtin ptr(to: &Int)(a0) @1:1-1:2
              return
            """),
        function: "main.main()",
        message: "the IR passes 'ptr(to: &Int)' an argument of type Bool, where it takes Int",
    ),
    IllTypedIR(
        testDescription: "an access to a field that its place's value doesn't have",
        text: main("""
              temp %0: Int
            bb0:
              begin a0 read %0.0 @1:1-1:2
              return
            """),
        function: "main.main()",
        message: "the IR names field 0 of a value of type Int",
    ),
    IllTypedIR(
        testDescription: "a call of the conversion from a UInt given an Int",
        text: main("bb0:\n  _ = call builtin \"Int(_: UInt)\"(1) @1:1-1:2\n  return"),
        function: "main.main()",
        message: "the IR passes 'Int(_: UInt)' an argument of type Int, where it takes UInt",
    ),
    IllTypedIR(
        testDescription: "a call given too few arguments",
        text: main("bb0:\n  _ = call builtin \"Int(_: UInt)\"() @1:1-1:2\n  return"),
        function: "main.main()",
        message: "the IR passes 'Int(_: UInt)' 0 arguments, where it takes 1",
    ),
    IllTypedIR(
        testDescription: "a call given too many arguments",
        text: main("bb0:\n  _ = call builtin \"Int(_: UInt)\"(1, 2) @1:1-1:2\n  return"),
        function: "main.main()",
        message: "the IR passes 'Int(_: UInt)' 2 arguments, where it takes 1",
    ),
    IllTypedIR(
        testDescription: "a call given one argument too few",
        text: main("bb0:\n  _ = call \"main.f(_: &Int, _: &Int)\"(1) @1:1-1:2\n  return", after: """
            func "main.f(_: &Int, _: &Int)"(_: &Int, _: &Int) -> Void {
              temp %0: Int
              temp %1: Int
            bb0:
              return
            }
            """),
        function: "main.main()",
        message: "the IR passes 'f(_: &Int, _: &Int)' 1 argument, where it takes 2",
    ),
    IllTypedIR(
        testDescription: "a store of what a call that returns nothing gives",
        text: main("  temp %0: Int\nbb0:\n  %0 @1:1-1:2 = call \"main.f()\"() @1:1-1:2\n  return", after: """
            func "main.f()"() -> Void {
            bb0:
              return
            }
            """),
        function: "main.main()",
        message: "the IR stores a value of type Void in a place of type Int",
    ),
    IllTypedIR(
        testDescription: "a return of a Bool from a function that returns an Int",
        text: main("bb0:\n  return", after: """
            func "main.f()"() -> Int {
              temp %0: Bool
            bb0:
              return read %0 @1:1-1:2
            }
            """),
        function: "main.f()",
        message: "the IR returns a value of type Bool from a function that returns Int",
    ),
    IllTypedIR(
        testDescription: "a return of nothing from a function that returns an Int",
        text: main("bb0:\n  return", after: """
            func "main.f()"() -> Int {
              temp %0: Bool
            bb0:
              return
            }
            """),
        function: "main.f()",
        message: "the IR returns nothing from a function that returns Int",
    ),
    IllTypedIR(
        testDescription: "a return of a value from a function that returns Void",
        text: main("bb0:\n  return", after: """
            func "main.f()"() -> Void {
              temp %0: Bool
            bb0:
              return read %0 @1:1-1:2
            }
            """),
        function: "main.f()",
        message: "the IR returns a value of type Bool from a function that returns Void",
    ),
    IllTypedIR(
        testDescription: "a function whose name spells another convention than its parameter's",
        text: main("bb0:\n  return", after: "func \"main.f(_: Int)\"(_: &Int) -> Void"),
        function: "main.f(_: Int)",
        message: "the IR names the function 'f(_: Int)', where its parameters name it 'f(_: &Int)'",
    ),
    IllTypedIR(
        testDescription: "a function whose name spells another label than its parameter's",
        text: main("bb0:\n  return", after: "func \"main.f(by: Int)\"(_: Int) -> Void"),
        function: "main.f(by: Int)",
        message: "the IR names the function 'f(by: Int)', where its parameters name it 'f(_: Int)'",
    ),
    IllTypedIR(
        testDescription: "a primary initializer whose name spells another type than its parameter's",
        text: main("bb0:\n  return", after: "init \"main.Pair(count: Bool)\"(count: Int) -> Pair"),
        function: "main.Pair(count: Bool)",
        message: "the IR names the function 'Pair(count: Bool)', where its parameters name it 'Pair(count: Int)'",
    ),
    IllTypedIR(
        testDescription: "a primary initializer that takes fewer values than its struct has fields",
        text: main("bb0:\n  return", after: "init \"main.Pair()\"() -> Pair"),
        function: "main.Pair()",
        message: "the IR's primary initializer of 'Pair' takes (), where it takes (count: Int)",
    ),
    IllTypedIR(
        testDescription: "a primary initializer that takes a value of another type than its struct's field",
        text: main("bb0:\n  return", after: "init \"main.Pair(count: Bool)\"(count: Bool) -> Pair"),
        function: "main.Pair(count: Bool)",
        message: "the IR's primary initializer of 'Pair' takes (count: Bool), where it takes (count: Int)",
    ),
    IllTypedIR(
        testDescription: "a primary initializer that borrows its struct's field",
        text: main("bb0:\n  return", after: "init \"main.Pair(count: &Int)\"(count: &Int) -> Pair"),
        function: "main.Pair(count: &Int)",
        message: "the IR's primary initializer of 'Pair' takes (count: &Int), where it takes (count: Int)",
    ),
    IllTypedIR(
        testDescription: "a parameter whose local borrows, where the function owns its argument",
        text: main("bb0:\n  return", after: """
            func "main.f(_: Int)"(_: Int) -> Void {
              param %0 n: &Int @1:1-1:2
            bb0:
              return
            }
            """),
        function: "main.f(_: Int)",
        message: "the IR declares %0 as a parameter of &Int, where its function declares a parameter of Int",
    ),
    IllTypedIR(
        testDescription: "a local that is no parameter, where the function declares one",
        text: main("bb0:\n  return", after: """
            func "main.f(_: &Int)"(_: &Int) -> Void {
              var %0 n: Int @1:1-1:2
            bb0:
              return
            }
            """),
        function: "main.f(_: &Int)",
        message: "the IR declares %0 as no parameter, where its function declares a parameter of &Int",
    ),
    IllTypedIR(
        testDescription: "a declaration of a parameter, whose argument holds its value from the start",
        text: main("bb0:\n  return", after: """
            func "main.f(_: &Int)"(_: &Int) -> Void {
              param %0 n: &Int @1:1-1:2
            bb0:
              declare %0
              return
            }
            """),
        function: "main.f(_: &Int)",
        message: "the IR declares the parameter %0 in its function's body",
    ),
    IllTypedIR(
        testDescription: "a read on another target of a temporary, which no source code names",
        text: main("  temp %0: Int\nbb0:\n  declare %0\n  other_target_read %0\n  return"),
        function: "main.main()",
        message: "the IR reads the temporary %0 on another target",
    ),
    IllTypedIR(
        testDescription: "a call that passes an access to an owned parameter",
        text: passing("begin a0 read %0 @1:1-1:2", "a0", to: "Int"),
        function: "main.main()",
        message: "the IR passes 'f(_: Int)' a read access, where it takes a constant or a value",
    ),
    IllTypedIR(
        testDescription: "a call that passes a value to a mutable parameter",
        text: passing("", "read %0 @1:1-1:2", to: "mutable &Int"),
        function: "main.main()",
        message: "the IR passes 'f(_: mutable &Int)' a value, where it takes a modify access",
    ),
    IllTypedIR(
        testDescription: "a call that passes a modify access to a borrowed parameter",
        text: passing("begin a0 modify %0 @1:1-1:2", "a0", to: "&Int"),
        function: "main.main()",
        message: "the IR passes 'f(_: &Int)' a modify access, where it takes a constant or a read access",
    ),
    IllTypedIR(
        testDescription: "a call that passes a place's value to a borrowed parameter, with no access to the place",
        text: passing("", "read %0 @1:1-1:2", to: "&Int"),
        function: "main.main()",
        message: "the IR passes 'f(_: &Int)' a value, where it takes a constant or a read access",
    ),
    IllTypedIR(
        testDescription: "a call that moves a place's value into a borrowed parameter",
        text: passing("", "move %0 @1:1-1:2", to: "&Int"),
        function: "main.main()",
        message: "the IR passes 'f(_: &Int)' a value, where it takes a constant or a read access",
    ),
    IllTypedIR(
        testDescription: "a 'ptr(to:)' lent its place by an access that doesn't say the call keeps the address",
        text: addressing("begin a0 modify %0 @1:1-1:2", "a0", lent: "mutable &"),
        function: "main.main()",
        message: "the IR passes 'ptr(to: mutable &Int)' a modify access, where it takes an addressed modify access",
    ),
    IllTypedIR(
        testDescription: "a 'ptr(to:)' passed a constant, which no place holds",
        text: addressing("", "1", lent: "&"),
        function: "main.main()",
        message: "the IR passes 'ptr(to: &Int)' a constant, where it takes an addressed access",
    ),
    IllTypedIR(
        testDescription: "a function that may keep an address, in the pointer it returns, lent a place by an access "
            + "that doesn't say so",
        text: passing("begin a0 modify %0 @1:1-1:2", "a0", to: "mutable &Int", returning: "*Int"),
        function: "main.main()",
        message: "the IR passes 'f(_: mutable &Int)' a modify access, where it takes an addressed modify access",
    ),
    IllTypedIR(
        testDescription: "a function that keeps no address lent a place by an access that says it may",
        text: passing("begin a0 modify %0 @1:1-1:2 addressed", "a0", to: "mutable &Int", returning: "Int"),
        function: "main.main()",
        message: "the IR passes 'f(_: mutable &Int)' an addressed modify access, where it takes a modify access",
    ),
    IllTypedIR(
        testDescription: "a function that may keep an address, in the pointer it returns, lent a place to read by an "
            + "access that doesn't say so",
        text: passing("begin a0 read %0 @1:1-1:2", "a0", to: "&Int", returning: "*Int"),
        function: "main.main()",
        message: "the IR passes 'f(_: &Int)' a read access, where it takes an addressed read access",
    ),
    IllTypedIR(
        testDescription: "a function that keeps no address lent a place to read by an access that says it may",
        text: passing("begin a0 read %0 @1:1-1:2 addressed", "a0", to: "&Int", returning: "Int"),
        function: "main.main()",
        message: "the IR passes 'f(_: &Int)' an addressed read access, where it takes a read access",
    ),
    IllTypedIR(
        testDescription: "a run that starts at a primary initializer",
        text: """
            struct Pair {
              var count: Int
            }
            main "main.Pair(count: Int)"
            init "main.Pair(count: Int)"(count: Int) -> Pair
            """,
        function: "main.Pair(count: Int)",
        message: "the IR starts a run at the primary initializer of 'Pair', which has no body",
    ),
    IllTypedIR(
        testDescription: "a read of a field of an Int",
        text: computing("operand read %0.0 @1:1-1:2", on: ["Int"], into: "Int"),
        function: "main.main()",
        message: "the IR names field 0 of a value of type Int",
    ),
    IllTypedIR(
        testDescription: "a read of a field that a struct doesn't have",
        text: computing("operand read %0.1 @1:1-1:2", on: ["Pair"], into: "Int"),
        function: "main.main()",
        message: "the IR names field 1 of a value of type Pair",
    ),
    IllTypedIR(
        testDescription: "a read of an element of an Int",
        text: computing("operand read %0[0] @1:1-1:2", on: ["Int"], into: "Int"),
        function: "main.main()",
        message: "the IR names element 0 of a value of type Int",
    ),
    IllTypedIR(
        testDescription: "a read of an element past an array's end",
        text: computing("operand read %0[2] @1:1-1:2", on: ["[2 of Int]"], into: "Int"),
        function: "main.main()",
        message: "the IR names element 2 of a value of type [2 of Int]",
    ),
    IllTypedIR(
        testDescription: "a read of an element at an index that an Int local holds",
        text: computing("operand read %0[%1] @1:1-1:2", on: ["[2 of Int]", "Int"], into: "Int"),
        function: "main.main()",
        message: "the IR names element at %1 of a value of type [2 of Int]",
    ),
    IllTypedIR(
        testDescription: "an index that an Int gives",
        text: computing("index 1 below 2", on: [], into: "UInt"),
        function: "main.main()",
        message: "the IR indexes with a value of type Int",
    ),
]
