import LLVM
@testable import RayoLLVM
import RayoCheckedProgram
import Testing

@Suite("How a function's arguments and result are passed")
struct PassModeTests {
    @Test func `a value of at most two scalars passes split into them, and returns in a struct of them`() throws {
        // A Pair's Bool and Int are two LLVM parameters, in the order the Pair declares them.
        try withEmitted(executable(structs + emptyMain + relaying("Pair"))) { module in
            let type = try function(named: "main.relay(_: &Pair)", in: module).type
            #expect(type.parameters.map(\.text) == ["i1", "i64"])
            #expect(type.result.text == "{ i1, i64 }")
        }
    }

    @Test func `a struct splits into the scalars of its fields, those of a struct inside it too`() throws {
        // A Nested holds a Bool, then a Flags of two Bools, which is more than two scalars in all.
        try withEmitted(executable(structs + emptyMain + relaying("Nested"))) { module in
            let type = try function(named: "main.relay(_: &Nested)", in: module).type
            #expect(type.parameters.map(\.text) == ["ptr", "ptr"])
            #expect(type.result.text == "void")
        }
    }

    @Test func `a large borrowed argument passes as the caller's place, and a large result in its slot`() throws {
        // The result's slot comes first, and the argument's place after it, each marked with what holds of it.
        try withEmitted(executable(structs + emptyMain + relaying("Trio"))) { module in
            let text = try function(named: "main.relay(_: &Trio)", in: module).text
            #expect(text.contains("(\(resultSlot) %0, \(borrowedPlace) %1)"))
        }
    }

    @Test func `a large borrowed argument passes a pointer to the place its access reaches, with no copy`() throws {
        // `main` passes its Trio to `first` through an access, and `first` reads the Trio's first Int.
        let functions = """
            main "main.main()"
            func "main.main()"() -> Void {
              temp %0: Trio
              temp %1: Int
            bb0:
              begin a0 read %0 @1:1-1:2
              %1 @1:1-1:2 = call "main.first(_: &Trio)"(a0) @1:1-1:2
              end a0
              return
            }
            func "main.first(_: &Trio)"(_: &Trio) -> Int {
              param %0 t: &Trio @1:1-1:1
              temp %1: Int
            bb0:
              %1 @1:1-1:2 = operand read %0.0 @1:1-1:2 @1:1-1:2
              return read %1 @1:1-1:2
            }
            """

        // `main` passes the Trio's slot itself, and `first` reads the Int through the pointer, copying nothing.
        try withEmitted(executable(structs + functions)) { module in
            let llvmMain = try function(named: RuntimeFunction.main.symbol, in: module)
            #expect(llvmMain.text.contains("call i64 @\"main.first(_: &Trio)\"(\(borrowedPlace) %0)"))
            let llvmFirst = try function(named: "main.first(_: &Trio)", in: module)
            #expect(instructions(.allocate, in: llvmFirst).map(\.allocatedType?.text) == ["i64"])
            #expect(llvmFirst.text.contains("getelementptr inbounds nuw %Trio, ptr %0, i32 0, i32 0"))
            #expect(!llvmFirst.text.contains("memcpy"))
        }
    }

    @Test func `a large result that starts a new local is written straight into the local's place`() throws {
        // `main` takes what `make` returns as its Trio.
        let main = """
            main "main.main()"
            func "main.main()"() -> Void {
              temp %0: Trio
            bb0:
              %0 @1:1-1:2 = call "main.make()"() @1:1-1:2
              return
            }
            """

        // The call is passed the Trio's slot, and nothing is copied after it.
        try withEmitted(executable(structs + main + making)) { module in
            let llvmMain = try function(named: RuntimeFunction.main.symbol, in: module)
            #expect(llvmMain.text.contains("call void @\"main.make()\"(\(resultSlot) %0)"))
            #expect(!llvmMain.text.contains("memcpy"))
        }
    }

    @Test func `a function that returns the local it builds its result in builds it in the caller's slot`() throws {
        // `make` builds its Trio through the slot's pointer, holding nothing of its own.
        try withEmitted(executable(structs + emptyMain + making)) { module in
            let llvmMake = try function(named: "main.make()", in: module)
            #expect(instructions(.allocate, in: llvmMake).isEmpty)
            #expect(llvmMake.text.contains("getelementptr inbounds nuw %Trio, ptr %0, i32 0, i32 0"))
            #expect(!llvmMake.text.contains("memcpy"))
        }
    }

    @Test func `a large value moves between places with memcpy, and is never loaded or stored whole`() throws {
        // `main` copies one Trio into another, then builds a Holder of the second, and `relay` returns its argument.
        let main = """
            main "main.main()"
            func "main.main()"() -> Void {
              temp %0: Trio
              temp %1: Trio
              temp %2: Holder
            bb0:
              %1 @1:1-1:2 = operand read %0 @1:1-1:2 @1:1-1:2
              %2 @1:1-1:2 = call "main.Holder(trio: Trio, flag: Bool)"(move %1 @1:1-1:2, true) @1:1-1:2
              return
            }
            """

        // Each copy is a memcpy of the Trio's 24 bytes, and no load or store is of a Trio or a Holder.
        try withEmitted(executable(structs + main + relaying("Trio"))) { module in
            let functions = try [
                function(named: RuntimeFunction.main.symbol, in: module),
                function(named: "main.relay(_: &Trio)", in: module),
            ]
            let copy = "call void @llvm.memcpy.p0.p0.i64(ptr align 8 %0, ptr align 8 %1, i64 24, i1 false)"
            #expect(functions[1].text.contains(copy))
            #expect(functions[0].text.components(separatedBy: "@llvm.memcpy").count == 3)
            let accessed = functions.flatMap { instructions(.load, in: $0).map(\.anyValue.type.text) }
                + functions.flatMap { instructions(.store, in: $0).map { $0.operand(at: 0).type.text } }
            #expect(!accessed.contains { $0.hasPrefix("%Trio") || $0.hasPrefix("%Holder") })
        }
    }

    @Test func `a call whose argument reads its destination writes its result to a new slot, copied in after`() throws {
        // `main` passes its Trio to `relay`, and keeps what it returns in the same Trio.
        let main = """
            main "main.main()"
            func "main.main()"() -> Void {
              temp %0: Trio
            bb0:
              begin a0 read %0 @1:1-1:2
              %0 @1:1-1:2 = call "main.relay(_: &Trio)"(a0) @1:1-1:2
              end a0
              return
            }
            """

        // The call writes to a slot of its own, which is copied into the Trio once the call has read it.
        try withEmitted(executable(structs + main + relaying("Trio"))) { module in
            let llvmMain = try function(named: RuntimeFunction.main.symbol, in: module)
            #expect(instructions(.allocate, in: llvmMain).count == 2)
            #expect(llvmMain.text.contains("""
                  call void @"main.relay(_: &Trio)"(\(resultSlot) %1, \(borrowedPlace) %0)
                  call void @llvm.memcpy.p0.p0.i64(ptr align 8 %0, ptr align 8 %1, i64 24, i1 false)
                """))
        }
    }

    @Test func `a struct whose field reads its destination is built in a new slot, copied in after`() throws {
        // `main` swaps its Ints' two fields, building the new Ints from the old one's fields.
        let main = """
            main "main.main()"
            func "main.main()"() -> Void {
              temp %0: Ints
            bb0:
              %0 @1:1-1:2 = call "main.Ints(a: Int, b: Int)"(read %0.1 @1:1-1:2, read %0.0 @1:1-1:2) @1:1-1:2
              return
            }
            """

        // Both fields are read and stored in a slot of their own, which is then copied into the Ints whole.
        try withEmitted(executable(structs + main)) { module in
            let llvmMain = try function(named: RuntimeFunction.main.symbol, in: module)
            #expect(instructions(.allocate, in: llvmMain).count == 2)
            #expect(llvmMain.text.contains("""
                  %7 = load i64, ptr %3, align 8
                  store i64 %7, ptr %6, align 8
                  %8 = load %Ints, ptr %1, align 8
                  store %Ints %8, ptr %0, align 8
                """))
        }
    }

    @Test(.timeLimit(.minutes(1)), arguments: Build.allCases)
    func `a function that takes four billion values with no scalars compiles at once, taking them as none`(
        build: Build,
    ) throws {
        // `main` fills an array of four billion Es, which take no memory, and passes it to `f`, which returns its
        // count. Walking each element to find the array's scalars would take minutes.
        let program = try executable("""
            struct E {
            }
            main "main.main()"
            init "main.E()"() -> E
            func "main.main()"() -> Void {
              let %0 a: [4000000000 of E] @1:1-1:1
              temp %1: E
              temp %2: UInt
            bb0:
              declare %0
              %1 @1:1-1:2 = call "main.E()"() @1:1-1:2
              %0 @1:1-1:2 = fill 4000000000 of read %1 @1:1-1:2 @1:1-1:2
              begin a0 read %0 @1:1-1:2
              %2 @1:1-1:2 = call "main.f(_: &[4000000000 of E])"(a0) @1:1-1:2
              end a0
              \(printUInt("%2", through: 1))
              return
            }
            func "main.f(_: &[4000000000 of E])"(_: &[4000000000 of E]) -> UInt {
              param %0 a: &[4000000000 of E] @1:1-1:1
            bb0:
              return UInt 4000000000
            }
            """)

        try withEmitted(program) { module in
            let type = try function(named: "main.f(_: &[4000000000 of E])", in: module).type
            #expect(type.parameters.isEmpty)
        }
        #expect(try !compile(program, for: build).isEmpty)
    }

    /// The structs the tests pass: a Pair of two scalars, a Trio and a Nested of three, a Holder of a Trio, a Flags
    /// of two Bools, and an Ints of two Ints, with the primary initializers of those the tests make.
    private let structs = """
        struct Pair {
          var flag: Bool
          var count: Int
        }
        struct Trio {
          var a: Int
          var b: Int
          var c: Bool
        }
        struct Holder {
          var trio: Trio
          var flag: Bool
        }
        struct Flags {
          var a: Bool
          var b: Bool
        }
        struct Nested {
          var flag: Bool
          var flags: Flags
        }
        struct Ints {
          var a: Int
          var b: Int
        }
        init "main.Trio(a: Int, b: Int, c: Bool)"(a: Int, b: Int, c: Bool) -> Trio
        init "main.Holder(trio: Trio, flag: Bool)"(trio: Trio, flag: Bool) -> Holder
        init "main.Ints(a: Int, b: Int)"(a: Int, b: Int) -> Ints

        """

    /// The attributes of a large result's slot, and of a large borrowed argument's place, as LLVM IR writes them.
    private let resultSlot = "ptr dead_on_unwind noalias writable sret(%Trio) align 8"
    private let borrowedPlace = "ptr noalias noundef nonnull readonly align 8 captures(none) dereferenceable(24)"

    /// `relay(_:)`, which returns the borrowed argument it is passed, of the type `type` names.
    private func relaying(_ type: String) -> String {
        """

        func "main.relay(_: &\(type))"(_: &\(type)) -> \(type) {
          param %0 value: &\(type) @1:1-1:2
        bb0:
          return read %0 @1:1-1:2
        }
        """
    }

    /// `make()`, which builds a Trio in a local and returns it.
    private let making = """

        func "main.make()"() -> Trio {
          temp %0: Trio
        bb0:
          %0 @1:1-1:2 = call "main.Trio(a: Int, b: Int, c: Bool)"(1, 2, true) @1:1-1:2
          return move %0 @1:1-1:2
        }
        """
}

@Suite("The rules that decide how an argument or a result is passed")
struct SignatureLoweringTests {
    @Test func `a small argument passes directly, but a mutable one, which passes as its place`() throws {
        try withModes { mode in
            #expect(mode(.borrowed, .int) == .direct([Scalar(steps: [], type: .int)]))
            #expect(mode(.owned, .int) == .direct([Scalar(steps: [], type: .int)]))
            #expect(mode(.mutable, .int) ==
                .callerPlace([.noAlias, .capturesNone, .noUndef, .nonNull, .dereferenceable(8), .align(8)]))
        }
    }

    @Test func `a large argument passes as a pointer, which a borrowed one never writes through`() throws {
        try withModes { mode in
            let pointer: [Attribute] = [.capturesNone, .noUndef, .nonNull, .dereferenceable(24), .align(8)]
            #expect(mode(.borrowed, trioType) == .callerPlace([.noAlias, .readOnly] + pointer))
            #expect(mode(.owned, trioType) == .filledSlot([.noAlias] + pointer))
            #expect(mode(.mutable, trioType) == .callerPlace([.noAlias] + pointer))
        }
    }

    @Test func `a value that takes no memory passes in no scalars, and a mutable one claims no bytes`() throws {
        try withModes { mode in
            #expect(mode(.owned, emptyType) == .direct([]))
            #expect(mode(.mutable, emptyType) ==
                .callerPlace([.noAlias, .capturesNone, .noUndef, .nonNull, .align(1)]))
        }
    }

    @Test func `an array splits into its elements' scalars, in order, so a small one passes directly`() throws {
        try withModes { mode in
            let pair = RayoType.array(count: 2, element: .int)
            #expect(mode(.borrowed, pair) == .direct([
                Scalar(steps: [.element(0)], type: .int), Scalar(steps: [.element(1)], type: .int),
            ]))
            #expect(mode(.borrowed, .array(count: 0, element: trioType)) == .direct([]))
            #expect(mode(.borrowed, .array(count: 1, element: trioType)) == .callerPlace([
                .noAlias, .readOnly, .capturesNone, .noUndef, .nonNull, .dereferenceable(24), .align(8),
            ]))
        }
    }

    @Test(.timeLimit(.minutes(1)))
    func `how an array passes is decided in the same time for any count`() throws {
        // An array of a billion arrays of Trios splits into nine billion scalars, so deciding takes too long, or runs
        // out of memory, unless it never lists them.
        let huge = RayoType.array(count: 1_000_000_000, element: .array(count: 3, element: trioType))
        try withModes { mode in
            #expect(mode(.borrowed, huge) == .callerPlace([
                .noAlias, .readOnly, .capturesNone, .noUndef, .nonNull, .dereferenceable(72_000_000_000), .align(8),
            ]))
        }
    }

    @Test(.timeLimit(.minutes(1)))
    func `an array of values with no scalars passes in none, decided in the same time for any count`() throws {
        // Four billion Empties split into no scalars, so the array is small, and walking each element takes too long.
        try withModes { mode in
            #expect(mode(.borrowed, .array(count: 4_000_000_000, element: emptyType)) == .direct([]))
        }
    }

    // A pointer that a parameter or the result holds may carry the address of a place lent to the function out of
    // the call, so no copy of the pointer that passes the place is known to end with the call.
    @Test func `an argument passed as a pointer may be kept where a parameter or the result holds a pointer`() throws {
        let holder = RayoType.named(.structure(StructID(index: 2, name: "Holder")))
        let signatures: [(others: [RayoType], result: RayoType, keepsAddress: Bool)] = [
            (others: [.pointer(.int)], result: .void, keepsAddress: true),
            (others: [.array(count: 2, element: holder)], result: .int, keepsAddress: true),
            (others: [], result: .pointer(.int), keepsAddress: true),
            (others: [], result: holder, keepsAddress: true),
            (others: [.int, trioType], result: .int, keepsAddress: false),
            (others: [], result: trioType, keepsAddress: false),
        ]
        let lent = [(ParameterConvention.mutable, RayoType.int), (.borrowed, trioType), (.owned, trioType)]
        try withSignatures { signature in
            for (others, result, keepsAddress) in signatures {
                let parameters = (lent + others.map { (.owned, $0) }).map { convention, type in
                    FunctionParameter(label: nil, convention: convention, type: type)
                }
                let captures: [Attribute] = keepsAddress ? [] : [.capturesNone]
                let int: [Attribute] = captures + [.noUndef, .nonNull, .dereferenceable(8), .align(8)]
                let trio: [Attribute] = captures + [.noUndef, .nonNull, .dereferenceable(24), .align(8)]
                let expected: [ParameterPassing] = [
                    .callerPlace([.noAlias] + int), .callerPlace([.noAlias, .readOnly] + trio),
                    .filledSlot([.noAlias] + trio),
                ]
                let passings = Array(signature(parameters, result).parameters.prefix(3))
                #expect(passings == expected, "a function that also takes \(others) and returns \(result)")
            }
        }
    }

    /// A Trio of two Ints and a Bool, which splits into three scalars, an Empty, which splits into none, and a Holder,
    /// which holds a pointer.
    private let table = TypeTable(structs: [
        StructType(name: "Trio", fields: [
            Field(name: "a", kind: .var, type: .int),
            Field(name: "b", kind: .var, type: .int),
            Field(name: "c", kind: .var, type: .bool),
        ]),
        StructType(name: "Empty", fields: []),
        StructType(name: "Holder", fields: [Field(name: "p", kind: .let, type: .pointer(.int))]),
    ])

    private var trioType: RayoType { .named(.structure(StructID(index: 0, name: "Trio"))) }
    private var emptyType: RayoType { .named(.structure(StructID(index: 1, name: "Empty"))) }

    /// Runs `body` with a function that says how a parameter of a convention and a type passes, under Rayo's
    /// convention, in a function that takes it alone and returns nothing, in a program whose structs are `table`'s.
    private func withModes(_ body: ((ParameterConvention, RayoType) -> ParameterPassing) throws -> Void) throws {
        try withProgramModule(for: .debug) { programModule in
            let lowering = SignatureLowering(types: LLVMTypes(table, in: programModule.emitter.context))
            try body { convention, type in
                let parameter = FunctionParameter(label: nil, convention: convention, type: type)
                return lowering.lower([parameter], returning: .void, in: programModule.emitter.context).parameters[0]
            }
        }
    }

    /// Runs `body` with a function that lowers the signature of a function that takes parameters and returns a value
    /// of a type, under Rayo's convention, in a program whose structs are `table`'s.
    private func withSignatures(
        _ body: (([FunctionParameter], RayoType) -> LoweredSignature) throws -> Void,
    ) throws {
        try withProgramModule(for: .debug) { programModule in
            let lowering = SignatureLowering(types: LLVMTypes(table, in: programModule.emitter.context))
            try body { parameters, result in
                lowering.lower(parameters, returning: result, in: programModule.emitter.context)
            }
        }
    }
}
