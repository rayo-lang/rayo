import RayoCheckedProgram
import RayoIR
import RayoSource
import Testing

/// Text that isn't Rayo IR, and the error the parser reports for it.
struct MalformedIR: CustomTestStringConvertible, Sendable {
    let testDescription: String
    let text: String
    let error: IRTextError
}

@Suite("Reading Rayo IR's text")
struct IRTextTests {
    @Test(arguments: malformedIR)
    func `text that isn't Rayo IR is reported at the line and column the parser stops at`(ir: MalformedIR) {
        #expect(throws: ir.error) { try IRParser.program(from: ir.text) }
    }

    @Test func `comments are skipped, and a function's parts may be laid out across lines in any way`() throws {
        let program = try IRParser.program(from: """
            // The program's one function.
            main "main.main()" func "main.main()"(
            ) -> Void { temp %0: Int bb0: %0 @1:1-1:2 = operand -9223372036854775808 @1:1-1:2 return }
            """)
        #expect(IRPrinter.text(of: program) == """
            main "main.main()"

            func "main.main()"() -> Void {
              temp %0: Int
            bb0:
              %0 @1:1-1:2 = operand -9223372036854775808 @1:1-1:2
              return
            }

            """)
    }

    @Test func `a range in a file other than the compiled one names its file, and reads back in that file`() throws {
        let text = """
            main "main.main()"

            func "main.main()"() -> Void {
              temp %0: Int
            bb0:
              %0 @1:1-1:2 = operand 1 @#1 2:3-2:4
              return
            }

            """
        let program = try IRParser.program(from: text)
        let main = try #require(program.main)
        let body = try #require(program.bodies[main])
        guard case .compute(_, _, let range) = try #require(body.blocks.first?.statements.first) else {
            Issue.record("the block starts with no computed value")
            return
        }
        let start = SourceLocation(line: 2, column: 3, offset: 0)
        let end = SourceLocation(line: 2, column: 4, offset: 0)
        #expect(range == SourceRange(start, end, in: SourceFileID(index: 1)))
        #expect(IRPrinter.text(of: program) == text)
    }

    @Test func `a C function, which has no body, its symbol and a call of it read back the same`() throws {
        // The symbol differs from the name's part before its parameters, so only the text can give it.
        let text = """
            main "main.main()"

            func "main.main()"() -> Void {
              temp %0: Int32
            bb0:
              %0 @1:1-1:2 = call "main.magnitude(_: Int32)"(Int32 -7) @1:1-1:2
              return
            }

            extern(c, "abs") func "main.magnitude(_: Int32)"(_: Int32) -> Int32

            """
        let program = try IRParser.program(from: text)
        #expect(IRPrinter.text(of: program) == text)
        #expect(program.functions[FunctionID(index: 1)].kind == .external(symbol: "abs"))
    }

    @Test func `two modules' functions of one name read back as two, each named by its module and its symbol its own`()
        throws {
        let text = """
            main "main.main()"

            func "main.main()"() -> Void {
            bb0:
              _ = call "main.show(_: Int)"(1) @1:1-1:2
              _ = call "std.show(_: Int)"(2) @1:1-1:2
              _ = call "std.abs(_: Int32)"(Int32 -3) @1:1-1:2
              return
            }

            func "main.show(_: Int)"(_: Int) -> Void

            func "std.show(_: Int)"(_: Int) -> Void

            extern(c, "abs") func "main.abs(_: Int32)"(_: Int32) -> Int32

            extern(c, "abs") func "std.abs(_: Int32)"(_: Int32) -> Int32

            """
        let program = try IRParser.program(from: text)
        #expect(IRPrinter.text(of: program) == text)

        // Each function is shown by its own name, and a Rayo function's symbol is its module's, while a C function's
        // is its C name.
        let functions = program.functions.ids.map { program.functions[$0] }
        #expect(functions.map(\.name) == ["main()", "show(_: Int)", "show(_: Int)", "abs(_: Int32)", "abs(_: Int32)"])
        #expect(functions.map(\.symbol) == ["main.main()", "main.show(_: Int)", "std.show(_: Int)", "abs", "abs"])

        // The calls reach the functions of the modules they name.
        let calls = try #require(program.bodies[FunctionID(index: 0)]).blocks[0].statements.map { statement in
            guard case .compute(_, .call(.function(let id), _), _) = statement else { return -1 }
            return id.index
        }
        #expect(calls == [1, 2, 4])
    }

    @Test func `a UInt local, a UInt constant and a conversion read back the same`() throws {
        let text = """
            main "main.main()"

            func "main.main()"() -> Void {
              var %0 x: UInt @1:1-1:1
              temp %1: Int
            bb0:
              %0 @1:1-1:2 = operand UInt 18446744073709551615 @1:1-1:2
              begin a0 read %0 @2:3-2:4
              %1 @2:1-2:2 = call builtin "Int(_: UInt)"(a0) @2:1-2:2
              end a0
              return
            }

            """
        let program = try IRParser.program(from: text)
        #expect(IRPrinter.text(of: program) == text)
    }

    @Test func `each parameter's label and convention, and where the source declares each local, read back the same`()
        throws {
        let text = """
            main "main.main()"

            func "main.main()"() -> Void {
            bb0:
              return
            }

            func "main.f(_: &Int, by: Int, into: mutable &Int)"(_: &Int, by: Int, into: mutable &Int) -> Void {
              param %0 x: &Int @1:8-1:9
              param %1 y: Int @1:20-1:21
              param %2 z: mutable &Int @1:36-1:37
              let %3 k: Int @2:7-2:8
              temp %4: Int
            bb0:
              return
            }

            """
        let program = try IRParser.program(from: text)
        #expect(IRPrinter.text(of: program) == text)
    }

    @Test func `an access begun, passed to a call and ended reads back the same`() throws {
        let text = """
            main "main.main()"

            func "main.main()"() -> Void {
              var %0 x: Int @1:1-1:1
              temp %1: Int
            bb0:
              %0 @1:1-1:2 = operand 1 @1:1-1:2
              begin a0 read %0 @2:3-2:4
              begin a1 modify %0 @2:6-2:7
              _ = call "main.show(_: &Int, _: Int)"(a0, 2) @1:1-1:2
              %1 @1:1-1:2 = operand 3 @1:1-1:2
              end a1
              end a0
              return
            }

            func "main.show(_: &Int, _: Int)"(_: &Int, _: Int) -> Void

            """
        let program = try IRParser.program(from: text)
        #expect(IRPrinter.text(of: program) == text)

        // The statements hold the accesses as they are written.
        let statements = try #require(program.bodies[FunctionID(index: 0)]).blocks[0].statements
        let access = Access(.read, to: Place(root: .local(LocalID(index: 0))), at: range(2, 3, 2, 4))
        #expect(statements[1] == .begin(AccessID(index: 0), access))
        let arguments: [CallArgument] = [.access(AccessID(index: 0)), .operand(.constant(.integer(2, .int)))]
        let show = Callee.function(FunctionID(index: 1))
        #expect(statements[3] == .compute(
            destination: nil, value: .call(show, arguments: arguments), range: range(1, 1, 1, 2),
        ))
        #expect(statements[5] == .end(AccessID(index: 1)))
    }

    @Test func `a local declared and retired, twice over, reads back the same`() throws {
        let text = """
            main "main.main()"

            func "main.main()"() -> Void {
              temp %0: Int
            bb0:
              declare %0
              %0 @1:1-1:2 = operand 1 @1:1-1:2
              begin a0 read %0 @1:1-1:2
              _ = call "main.show(_: &Int)"(a0) @1:1-1:2
              end a0
              retire %0
              declare %0
              %0 @1:1-1:2 = operand 2 @1:1-1:2
              begin a1 read %0 @1:1-1:2
              _ = call "main.show(_: &Int)"(a1) @1:1-1:2
              end a1
              retire %0
              return
            }

            func "main.show(_: &Int)"(_: &Int) -> Void

            """
        let program = try IRParser.program(from: text)
        #expect(IRPrinter.text(of: program) == text)

        // Each retirement names the local it ends the life of.
        let statements = try #require(program.bodies[FunctionID(index: 0)]).blocks[0].statements
        #expect(statements[5] == .retire(LocalID(index: 0)))
        #expect(statements[11] == .retire(LocalID(index: 0)))
    }

    @Test func `a struct's 'var' and 'let' fields read back the same`() throws {
        let text = """
            struct Enemy {
              var hp: Int
              let armor: UInt
            }

            """
        let program = try IRParser.program(from: text)
        #expect(IRPrinter.text(of: program) == text)
        #expect(program.types.structs.first?.fields == [
            Field(name: "hp", kind: .var, type: .int), Field(name: "armor", kind: .let, type: .uint),
        ])
    }

    @Test func `array types, and an array made of its elements, read back the same`() throws {
        let text = """
            struct Grid {
              var rows: [2 of [3 of Bool]]
            }

            main "main.main()"

            func "main.main()"() -> Void {
              var %0 a: [2 of Int] @1:1-1:1
              temp %1: [0 of Grid]
            bb0:
              %0 @1:1-1:2 = array of Int(1, move %0 @2:3-2:4) @1:1-1:2
              %1 @1:1-1:2 = array of Grid() @1:1-1:2
              return
            }

            """
        let program = try IRParser.program(from: text)
        #expect(IRPrinter.text(of: program) == text)

        // The array names its element type, and holds its elements in order.
        let statements = try #require(program.bodies[FunctionID(index: 0)]).blocks[0].statements
        let elements: [Operand] = [
            .constant(.integer(1, .int)),
            .move(Place(root: .local(LocalID(index: 0))), at: range(2, 3, 2, 4)),
        ]
        #expect(statements[0] == .compute(
            destination: Destination(Place(root: .local(LocalID(index: 0))), at: range(1, 1, 1, 2)),
            value: .array(elements, of: .int), range: range(1, 1, 1, 2),
        ))
    }

    @Test func `an array filled with copies of a value reads back the same`() throws {
        let text = """
            main "main.main()"

            func "main.main()"() -> Void {
              let %0 a: Int @1:1-1:1
              temp %1: [3 of Int]
              temp %2: [0 of [3 of Int]]
            bb0:
              %1 @1:1-1:2 = fill 3 of read %0 @2:3-2:4 @1:1-1:2
              %2 @1:1-1:2 = fill 0 of read %1 @1:1-1:2 @1:1-1:2
              return
            }

            """
        let program = try IRParser.program(from: text)
        #expect(IRPrinter.text(of: program) == text)

        // The array holds as many copies as it says, of the value its operand reads.
        let statements = try #require(program.bodies[FunctionID(index: 0)]).blocks[0].statements
        #expect(statements[0] == .compute(
            destination: Destination(Place(root: .local(LocalID(index: 1))), at: range(1, 1, 1, 2)),
            value: .filledArray(.read(Place(root: .local(LocalID(index: 0))), at: range(2, 3, 2, 4)), count: 3),
            range: range(1, 1, 1, 2),
        ))
    }

    @Test func `an index, and elements at an index the text writes or a local holds, read back the same`() throws {
        let text = """
            main "main.main()"

            func "main.main()"() -> Void {
              var %0 grid: [2 of [3 of Int]] @1:1-1:1
              temp %1: UInt
              temp %2: Int
            bb0:
              %1 @1:1-1:2 = index UInt 4 below 3 @2:3-2:4
              %2 @1:1-1:2 = operand read %0[1][%1] @1:1-1:2 @1:1-1:2
              return
            }

            """
        let program = try IRParser.program(from: text)
        #expect(IRPrinter.text(of: program) == text)

        // The index names the array's count, and the read steps into the element at `1`, then the one at `%1`.
        let statements = try #require(program.bodies[FunctionID(index: 0)]).blocks[0].statements
        #expect(statements[0] == .compute(
            destination: Destination(Place(root: .local(LocalID(index: 1))), at: range(1, 1, 1, 2)),
            value: .index(.constant(.integer(4, .uint)), below: 3), range: range(2, 3, 2, 4),
        ))
        let element = Place(root: .local(LocalID(index: 0)), steps: [.element(1), .elementAt(LocalID(index: 1))])
        #expect(statements[1] == .compute(
            destination: Destination(Place(root: .local(LocalID(index: 2))), at: range(1, 1, 1, 2)),
            value: .operand(.read(element, at: range(1, 1, 1, 2))), range: range(1, 1, 1, 2),
        ))
    }

    @Test func `a pointer type, the address 'ptr(to:)' takes, and places at a pointer's address read back the same`()
        throws {
        let text = """
            main "main.main()"

            func "main.main()"() -> Void {
              var %0 x: Int @1:1-1:1
              let %1 p: **Int @1:1-1:1
              temp %2: *Int
            bb0:
              begin a0 modify %0 @2:3-2:4 addressed
              %2 @1:1-1:2 = call builtin ptr(to: mutable &Int)(a0) @1:1-1:2
              end a0
              *%2 @1:1-1:2 = operand 5 @1:1-1:2
              %0 @1:1-1:2 = operand read *%2 @1:1-1:2 @1:1-1:2
              return
            }

            """
        let program = try IRParser.program(from: text)
        #expect(IRPrinter.text(of: program) == text)

        // The call takes the address of an Int it may change, which its access says the call keeps, and the store
        // and the read step through the pointer.
        let body = try #require(program.bodies[FunctionID(index: 0)])
        #expect(body.locals[1].type == .pointer(.pointer(.int)))
        let statements = body.blocks[0].statements
        let lent = Place(root: .local(LocalID(index: 0)))
        #expect(statements[0] == .begin(AccessID(index: 0), Access(.modify, to: lent, at: range(2, 3, 2, 4),
                                                                   isAddressed: true)))
        let address = Callee.builtin(.address(of: .int, lent: .mutable))
        #expect(statements[1] == .compute(
            destination: Destination(Place(root: .local(LocalID(index: 2))), at: range(1, 1, 1, 2)),
            value: .call(address, arguments: [.access(AccessID(index: 0))]), range: range(1, 1, 1, 2),
        ))
        let pointee = Place(root: .pointee(of: LocalID(index: 2)))
        #expect(statements[3] == .compute(
            destination: Destination(pointee, at: range(1, 1, 1, 2)),
            value: .operand(.constant(.integer(5, .int))), range: range(1, 1, 1, 2),
        ))
        #expect(statements[4] == .compute(
            destination: Destination(Place(root: .local(LocalID(index: 0))), at: range(1, 1, 1, 2)),
            value: .operand(.read(pointee, at: range(1, 1, 1, 2))), range: range(1, 1, 1, 2),
        ))
    }

    @Test func `a pointer's methods read back the same, each written with its parameters, and a cast's result`()
        throws {
        let text = """
            main "main.main()"

            func "main.main()"() -> Void {
              temp %0: *Int
              temp %1: *Int
              temp %2: *UInt8
              temp %3: Int
            bb0:
              %1 @1:1-1:2 = call builtin advanced(_: *Int, by: Int)(read %0 @1:1-1:2, -1) @1:1-1:2
              %2 @1:1-1:2 = call builtin cast(_: *Int) -> *UInt8(read %0 @1:1-1:2) @1:1-1:2
              %3 @1:1-1:2 = call builtin distance(_: *Int, to: *Int)(read %0 @1:1-1:2, read %1 @1:1-1:2) @1:1-1:2
              return
            }

            """
        let program = try IRParser.program(from: text)
        #expect(IRPrinter.text(of: program) == text)

        // Each call passes the pointer it is made through first.
        let statements = try #require(program.bodies[FunctionID(index: 0)]).blocks[0].statements
        let pointer = CallArgument.operand(.read(Place(root: .local(LocalID(index: 0))), at: range(1, 1, 1, 2)))
        let advanced = Callee.builtin(.advanced(of: .int))
        #expect(statements[0] == .compute(
            destination: Destination(Place(root: .local(LocalID(index: 1))), at: range(1, 1, 1, 2)),
            value: .call(advanced, arguments: [pointer, .operand(.constant(.integer(-1, .int)))]),
            range: range(1, 1, 1, 2),
        ))
        #expect(statements[1] == .compute(
            destination: Destination(Place(root: .local(LocalID(index: 2))), at: range(1, 1, 1, 2)),
            value: .call(.builtin(.cast(from: .int, to: .scalar(.uint8))), arguments: [pointer]),
            range: range(1, 1, 1, 2),
        ))
        let other = CallArgument.operand(.read(Place(root: .local(LocalID(index: 1))), at: range(1, 1, 1, 2)))
        #expect(statements[2] == .compute(
            destination: Destination(Place(root: .local(LocalID(index: 3))), at: range(1, 1, 1, 2)),
            value: .call(.builtin(.distance(of: .int)), arguments: [pointer, other]), range: range(1, 1, 1, 2),
        ))
    }
}

/// The range the text writes `@startLine:startColumn-endLine:endColumn`, which names no offsets.
private func range(_ startLine: Int, _ startColumn: Int, _ endLine: Int, _ endColumn: Int) -> SourceRange {
    SourceRange(
        SourceLocation(line: startLine, column: startColumn, offset: 0),
        SourceLocation(line: endLine, column: endColumn, offset: 0),
    )
}

private let malformedIR = [
    MalformedIR(
        testDescription: "a character no token starts with",
        text: "struct Pair {\n  var count: Int$\n}",
        error: IRTextError(line: 2, column: 17, message: "unexpected character '$'"),
    ),
    MalformedIR(
        testDescription: "a quoted name with no closing quote",
        text: "main \"main.main()\nfunc",
        error: IRTextError(line: 1, column: 6, message: "a quoted name with no closing quote"),
    ),
    MalformedIR(
        testDescription: "a token where another is expected",
        text: "func \"main.f()\"() Void",
        error: IRTextError(line: 1, column: 19, message: "expected '->', found 'Void'"),
    ),
    MalformedIR(
        testDescription: "a type no struct declares",
        text: "struct Pair {\n  var count: Count\n}",
        error: IRTextError(line: 2, column: 14, message: "no type is named 'Count'"),
    ),
    MalformedIR(
        testDescription: "a field that is neither a 'var' nor a 'let'",
        text: "struct Pair {\n  count: Int\n}",
        error: IRTextError(line: 2, column: 3, message: "expected 'var' or 'let', found 'count'"),
    ),
    MalformedIR(
        testDescription: "an element step without its ']'",
        text: "func \"main.f()\"() -> Void {\n  temp %0: [2 of Int]\nbb0:\n  return read %0[1 @1:1-1:2\n}",
        error: IRTextError(line: 4, column: 20, message: "expected ']', found '@'"),
    ),
    MalformedIR(
        testDescription: "an array type without 'of'",
        text: "struct Pair {\n  var counts: [2 Int]\n}",
        error: IRTextError(line: 2, column: 18, message: "expected 'of', found 'Int'"),
    ),
    MalformedIR(
        testDescription: "a struct declared twice",
        text: "struct Pair {\n}\nstruct Pair {\n}",
        error: IRTextError(line: 3, column: 8, message: "struct 'Pair' is declared twice"),
    ),
    MalformedIR(
        testDescription: "a function's name that no module qualifies",
        text: "func \"f()\"() -> Void",
        error: IRTextError(
            line: 1, column: 6,
            message: "expected a function's name qualified by its module, such as \"main.f()\", found \"f()\"",
        ),
    ),
    MalformedIR(
        testDescription: "a call of a function the text doesn't declare",
        text: "func \"main.f()\"() -> Void {\nbb0:\n  _ = call \"main.g()\"() @1:1-1:2\n  return\n}",
        error: IRTextError(line: 3, column: 12, message: "no function is named \"main.g()\""),
    ),
    MalformedIR(
        testDescription: "a call of a built-in the prelude doesn't have",
        text: "func \"main.f()\"() -> Void {\nbb0:\n  _ = call builtin \"print()\"() @1:1-1:2\n  return\n}",
        error: IRTextError(line: 3, column: 20, message: "no built-in is named \"print()\""),
    ),
    MalformedIR(
        testDescription: "a 'ptr(to:)' that owns its argument, which no form of it does",
        text: "func \"main.f()\"() -> Void {\nbb0:\n  _ = call builtin ptr(to: Int)() @1:1-1:2\n  return\n}",
        error: IRTextError(line: 3, column: 20, message: "no built-in is named 'ptr(to: Int)'"),
    ),
    MalformedIR(
        testDescription: "a call of a pointer's method on a value that isn't a pointer",
        text: "func \"main.f()\"() -> Void {\nbb0:\n  _ = call builtin advanced(_: Int, by: Int)(1, 2) @1:1-1:2\n"
            + "  return\n}",
        error: IRTextError(line: 3, column: 20, message: "no built-in is named 'advanced(_: Int, by: Int)'"),
    ),
    MalformedIR(
        testDescription: "a cast that doesn't write the pointer it gives",
        text: "func \"main.f()\"() -> Void {\nbb0:\n  _ = call builtin cast(_: *Int)(1) @1:1-1:2\n  return\n}",
        error: IRTextError(line: 3, column: 20, message: "no built-in is named 'cast(_: *Int)'"),
    ),
    MalformedIR(
        testDescription: "an operation the IR doesn't have",
        text: "func \"main.f()\"() -> Void {\nbb0:\n  _ = shift 1, 2 @1:1-1:2\n  return\n}",
        error: IRTextError(line: 3, column: 7, message: "no operation is named 'shift'"),
    ),
    MalformedIR(
        testDescription: "a local numbered out of order",
        text: "func \"main.f()\"() -> Void {\n  temp %1: Int\nbb0:\n  return\n}",
        error: IRTextError(line: 2, column: 9, message: "expected the local %0"),
    ),
    MalformedIR(
        testDescription: "a use of a local the function doesn't declare",
        text: "func \"main.f()\"() -> Void {\n  temp %0: Int\nbb0:\n  return read %1 @1:1-1:2\n}",
        error: IRTextError(line: 4, column: 16, message: "no local is numbered %1"),
    ),
    MalformedIR(
        testDescription: "an access that no statement begins",
        text: "func \"main.f()\"() -> Void {\nbb0:\n  end a2\n  return\n}",
        error: IRTextError(line: 3, column: 7, message: "no statement begins a2"),
    ),
    MalformedIR(
        testDescription: "an access begun twice",
        text: "func \"main.f()\"() -> Void {\n  temp %0: Int\nbb0:\n  begin a0 read %0 @1:1-1:2\n"
            + "  begin a0 read %0 @1:1-1:2\n  return\n}",
        error: IRTextError(line: 5, column: 9, message: "a0 is begun twice"),
    ),
    MalformedIR(
        testDescription: "a block labelled out of order",
        text: "func \"main.f()\"() -> Void {\nbb1:\n  return\n}",
        error: IRTextError(line: 2, column: 1, message: "expected the label bb0"),
    ),
    MalformedIR(
        testDescription: "a jump to a block the function doesn't have",
        text: "func \"main.f()\"() -> Void {\nbb0:\n  goto bb3\n}",
        error: IRTextError(line: 3, column: 8, message: "no block is labelled bb3"),
    ),
    MalformedIR(
        testDescription: "a declaration of a local the function doesn't hold",
        text: "func \"main.f()\"() -> Void {\nbb0:\n  declare %0\n}",
        error: IRTextError(line: 3, column: 12, message: "no local is numbered %0"),
    ),
    MalformedIR(
        testDescription: "a retirement of a local the function doesn't hold",
        text: "func \"main.f()\"() -> Void {\nbb0:\n  retire %0\n}",
        error: IRTextError(line: 3, column: 11, message: "no local is numbered %0"),
    ),
    MalformedIR(
        testDescription: "a block that ends without a terminator",
        text: "func \"main.f()\"() -> Void {\nbb0:\n}",
        error: IRTextError(line: 3, column: 1, message: "expected a statement or a terminator, found '}'"),
    ),
    MalformedIR(
        testDescription: "an Int constant too large for an Int",
        text: "func \"main.f()\"() -> Int {\nbb0:\n  return 9223372036854775808\n}",
        error: IRTextError(line: 3, column: 10, message: "Int can't hold 9223372036854775808"),
    ),
    MalformedIR(
        testDescription: "the function a run starts at named twice",
        text: "func \"main.f()\"() -> Void\nmain \"main.f()\"\nmain \"main.f()\"",
        error: IRTextError(line: 3, column: 1, message: "the function a run starts at is named twice"),
    ),
]
