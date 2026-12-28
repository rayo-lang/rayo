import LLVM
@testable import RayoLLVM
import RayoCheckedModule
import Testing

@Suite("How a function's arguments and result are passed")
struct PassModeTests {
    @Test func `a value of at most two scalars passes split into them, and returns in a struct of them`() throws {
        // A Pair's Bool and Int are two LLVM parameters, in the order the Pair declares them.
        try withEmitted(executable(relaying("Pair", "Pair(flag: true, count: 1)") + structs)) { module in
            let type = try function(named: "main.relay(_: &Pair)", in: module).type
            #expect(type.parameters.map(\.text) == ["i1", "i64"])
            #expect(type.result.text == "{ i1, i64 }")
        }
    }

    @Test func `a struct splits into the scalars of its fields, those of a struct inside it too`() throws {
        // A Nested holds a Bool, then a Flags of two Bools, which is more than two scalars in all.
        let nested = "Nested(flag: true, flags: Flags(a: true, b: false))"
        try withEmitted(executable(relaying("Nested", nested) + structs)) { module in
            let type = try function(named: "main.relay(_: &Nested)", in: module).type
            #expect(type.parameters.map(\.text) == ["ptr", "ptr"])
            #expect(type.result.text == "void")
        }
    }

    @Test func `a large borrowed argument passes as the caller's place, and a large result in its slot`() throws {
        // The result's slot comes first, and the argument's place after it, each marked with what holds of it.
        try withEmitted(executable(relaying("Trio", "Trio(a: 1, b: 2, c: true)") + structs)) { module in
            let text = try function(named: "main.relay(_: &Trio)", in: module).text
            #expect(text.contains("(\(resultSlot) %0, \(borrowedPlace) %1)"))
        }
    }

    @Test func `a large borrowed argument passes a pointer to the place its access reaches, with no copy`() throws {
        // `main` passes its Trio to `first` through an access, and `first` reads the Trio's first Int.
        let source = """
            func main() {
                let t = Trio(a: 1, b: 2, c: true)
                print(first(&t))
            }
            func first(_ t: &Trio) -> Int {
                t.a
            }
            """

        // `main` passes the Trio's slot itself, and `first` reads the Int through the pointer, copying nothing.
        try withEmitted(executable(source + structs)) { module in
            let llvmMain = try function(named: RuntimeFunction.main.symbol, in: module)
            #expect(llvmMain.text.contains("call i64 @.Y4mainF5first0RNB_4TrioEE(\(borrowedPlace) %0)"))
            let llvmFirst = try function(named: "main.first(_: &Trio)", in: module)
            #expect(instructions(.allocate, in: llvmFirst).isEmpty)
            #expect(llvmFirst.text.contains("getelementptr inbounds nuw %Trio, ptr %0, i32 0, i32 0"))
            #expect(!llvmFirst.text.contains("memcpy"))
        }
    }

    @Test func `a large result that starts a new local is written straight into the local's place`() throws {
        // `main` takes what `make` returns as its Trio.
        let source = """
            func main() {
                let t = make()
                print(t.a)
            }
            """

        // The call is passed the Trio's slot, and nothing is copied after it.
        try withEmitted(executable(source + making + structs)) { module in
            let llvmMain = try function(named: RuntimeFunction.main.symbol, in: module)
            #expect(llvmMain.text.contains("call void @.Y4mainF4makeE(\(resultSlot) %0)"))
            #expect(!llvmMain.text.contains("memcpy"))
        }
    }

    @Test func `a function that returns the local it builds its result in builds it in the caller's slot`() throws {
        // `make` builds its Trio through the slot's pointer, holding nothing of its own.
        let source = """
            func main() {
                _ = make()
            }
            """
        try withEmitted(executable(source + making + structs)) { module in
            let llvmMake = try function(named: "main.make()", in: module)
            #expect(instructions(.allocate, in: llvmMake).isEmpty)
            #expect(llvmMake.text.contains("getelementptr inbounds nuw %Trio, ptr %0, i32 0, i32 0"))
            #expect(!llvmMake.text.contains("memcpy"))
        }
    }

    @Test func `a large value moves between places with memcpy, and is never loaded or stored whole`() throws {
        // `main` builds a Holder of a copy of its Trio, and `relay` returns a copy of its argument.
        let source = """
            func main() {
                let t = Trio(a: 1, b: 2, c: true)
                let h = Holder(trio: copy t, flag: true)
                print(h.flag)
                _ = relay(&t)
            }
            func relay(_ value: &Trio) -> Trio {
                copy value
            }
            """

        // Each copy is a memcpy of the Trio's 24 bytes, and no load or store is of a Trio or a Holder.
        try withEmitted(executable(source + structs)) { module in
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

    @Test func `a large value is copied with memmove to or from an address, and with memcpy between locals`() throws {
        // Each function makes one copy, and a library keeps all three, which no code calls.
        let source = """
            func fromAddress(_ t: mutable &Trio, _ p: *Trio) { t = unsafe copy p.pointee }
            func toAddress(_ t: &Trio, _ p: *Trio) { unsafe { p.pointee = copy t } }
            func between(_ t: mutable &Trio, _ u: &Trio) { t = copy u }
            """

        // Only a place at an address may overlap part of the other.
        let copies = [
            (name: "fromAddress", made: "memmove", other: "memcpy"),
            (name: "toAddress", made: "memmove", other: "memcpy"),
            (name: "between", made: "memcpy", other: "memmove"),
        ]

        // Each function calls the one intrinsic, and not the other.
        try withEmitted(ownedProgram(source + structs)) { module in
            for (name, made, other) in copies {
                let function = try #require(module.functions.first { $0.name.contains(name) })
                #expect(function.text.contains("@llvm.\(made)."))
                #expect(!function.text.contains("@llvm.\(other)."))
            }
        }
    }

    @Test func `a call whose argument reads its destination writes its result to a new slot, copied in after`() throws {
        // `main` passes its Trio to `relay`, and keeps what it returns in the same Trio.
        let source = """
            func main() {
                var t = Trio(a: 1, b: 2, c: true)
                t = relay(&t)
                print(t.a)
            }
            func relay(_ value: &Trio) -> Trio {
                copy value
            }
            """

        // The call writes to a slot of its own, which is copied into the Trio once the call has read it.
        try withEmitted(executable(source + structs)) { module in
            let llvmMain = try function(named: RuntimeFunction.main.symbol, in: module)
            #expect(instructions(.allocate, in: llvmMain).count == 2)
            #expect(llvmMain.text.contains("""
                  call void @.Y4mainF5relay0RNB_4TrioEE(\(resultSlot) %1, \(borrowedPlace) %0)
                  call void @llvm.memcpy.p0.p0.i64(ptr align 8 %0, ptr align 8 %1, i64 24, i1 false)
                """))
        }
    }

    // `replace` makes no other copy, so each copy takes a call's result out of a slot of its own.
    @Test(arguments: [
        // The address is taken of the destination, or of the payload of it that a `when` lends for change.
        ("func replace(_ t: mutable &Trio) { let p = unsafe ptr(to: mutable t); t = read(p) }", copies: 1),
        ("""
            func replace(_ e: mutable &Event) {
                when mutable e {
                    .moved(t) { e = event(unsafe ptr(to: mutable t)) }
                    .stopped {}
                }
            }
            """, copies: 1),
        // The destination itself lies at an address, though the call takes no pointer.
        ("func replace(_ p: *Trio) { unsafe { p.pointee = make(3) } }", copies: 1),
        // No code takes the destination's address, nor that of the local a `when` matches.
        ("func replace(_ t: mutable &Trio) { t = make(3) }", copies: 0),
        ("func replace(_ e: mutable &Event) { when mutable e { .moved(t) { t = make(3) } .stopped {} } }", copies: 0),
    ])
    func `a call writes its result straight into its destination only where no pointer may reach it`(
        replace: String,
        copies: Int,
    ) throws {
        // A library keeps `replace`, which no code calls.
        let source = replace + """

            func make(_ a: Int) -> Trio { Trio(a: a, b: 2, c: true) }
            func read(_ p: *Trio) -> Trio { unsafe copy p.pointee }
            func event(_ p: *Trio) -> Event { Event.moved(unsafe copy p.pointee) }
            enum Event { case moved(Trio), stopped }
            """
        try withEmitted(ownedProgram(source + structs)) { module in
            let function = try #require(module.functions.first { $0.name.contains("replace") })
            #expect(function.text.components(separatedBy: "@llvm.memcpy").count == copies + 1)
        }
    }

    // A library keeps `name`, which no code calls.
    @Test(arguments: [
        "func name(_ t: &Trio) { ref let u = &t; read(u) }",
        "func name(_ e: &Event) { when &e { .moved(t) { read(t) } .stopped {} } }",
    ])
    func `a name that borrows a large place copies nothing`(name: String) throws {
        let source = name + """

            func read(_ t: &Trio) {}
            enum Event { case moved(Trio), stopped }
            """
        try withEmitted(ownedProgram(source + structs)) { module in
            let function = try #require(module.functions.first { $0.name.contains("name") })
            #expect(!function.text.contains("@llvm.mem"))
        }
    }

    @Test func `a call that reads a borrowed place writes its result straight into a local apart from it`() throws {
        let source = """
            func name(_ t: &Trio) -> Int {
                ref let u = &t
                let v = turned(u)
                return v.a
            }
            func turned(_ t: &Trio) -> Trio { Trio(a: t.b, b: t.a, c: t.c) }
            """
        try withEmitted(ownedProgram(source + structs)) { module in
            let function = try #require(module.functions.first { $0.name.contains("name") })
            #expect(!function.text.contains("@llvm.mem"))
        }
    }

    @Test func `a struct whose field reads its destination is built in a new slot, copied in after`() throws {
        // `main` swaps its Ints' two fields, building the new Ints from the old one's fields.
        let source = """
            func main() {
                var x = Ints(a: 1, b: 2)
                x = Ints(a: x.b, b: x.a)
                print(x.a)
            }
            """

        // Both fields are read and stored in a slot of their own, which is then copied into the Ints whole.
        try withEmitted(executable(source + structs)) { module in
            let llvmMain = try function(named: RuntimeFunction.main.symbol, in: module)
            #expect(instructions(.allocate, in: llvmMain).count == 2)
            #expect(llvmMain.text.contains("""
                  %9 = load i64, ptr %5, align 8
                  store i64 %9, ptr %8, align 8
                  %10 = load %Ints, ptr %1, align 8
                  store %Ints %10, ptr %0, align 8
                """))
        }
    }

    @Test(arguments: Build.allCases)
    func `a function that takes an array of values with no scalars takes none, found without a visit to each element`(
        build: Build,
    ) throws {
        // `main` fills an array of 2^63 - 1 Es, which take no memory, and passes it to `f`, which returns its count. A
        // walk of each element to find the array's scalars would never end.
        let program = try executable("""
            func main() {
                let e = E()
                let a: [9223372036854775807 of E] = .init(repeating: consume e)
                print(f(&a))
            }
            func f(_ a: &[9223372036854775807 of E]) -> UInt {
                a.count
            }
            struct E
            """)

        try withEmitted(program) { module in
            let type = try function(named: "main.f(_: &[9223372036854775807 of E])", in: module).type
            #expect(type.parameters.isEmpty)
        }
        #expect(try !compile(program, for: build).isEmpty)
    }

    // A part that takes memory leaves room on the stack for 2^26 of it, and one that takes none, for any number.
    @Test(arguments: [(part: "[0 of Int]", levels: 60), (part: "[1 of Int]", levels: 26)], Build.allCases)
    func `structs that each hold two of the one before compile without walking every part of the last`(
        structs: (part: String, levels: Int),
        build: Build,
    ) throws {
        // The last struct holds 2^levels S0s. A walk of 2^60 of them for a parameter, result or copy would never end,
        // and one of 2^26 that take memory would take more of it than most hosts have.
        let last = "S\(structs.levels)"
        let doubled = (1...structs.levels)
            .map { "struct S\($0)(var a: S\($0 - 1), var b: S\($0 - 1))" }
            .joined(separator: "\n")
        let program = try ownedProgram("""
            func relay(_ value: &\(last)) -> \(last) {
                copy value
            }
            func relay(_ value: &Counted) -> Counted {
                copy value
            }
            struct Counted(var count: Int, var last: \(last))
            struct S0(var part: \(structs.part))
            \(doubled)
            """)

        #expect(try !compile(program, for: build).isEmpty)
    }

    @Test(arguments: [
        ("register", false), ("registerThrough", false), ("reads", true), ("change", true), ("changeThrough", true),
    ])
    func `a function declares that it captures no argument only where no code it reaches may keep an address`(
        name: String,
        capturesNone: Bool,
    ) throws {
        // `reads` takes a pointer, and `change` has C change what it kept, but neither keeps an address of the Trio.
        let source = """
            extern(c) func stash(_ p: *Int)
            extern(c) func poke()
            func main() {
                var t = Trio(a: 1, b: 2, c: true)
                registerThrough(mutable t)
                changeThrough(mutable t)
                reads(mutable t, unsafe ptr(to: t.b))
            }
            func registerThrough(_ t: mutable &Trio) { register(mutable t) }
            func register(_ t: mutable &Trio) { unsafe stash(ptr(to: mutable t.a)) }
            func reads(_ t: mutable &Trio, _ p: *Int) { t.a = unsafe p.pointee }
            func changeThrough(_ t: mutable &Trio) { change(mutable t) }
            func change(_ t: mutable &Trio) {
                unsafe poke()
                t.b = 3
            }
            """
        try withEmitted(executable(source + structs)) { module in
            let parameters = name == "reads" ? "_: mutable &Trio, _: *Int" : "_: mutable &Trio"
            let text = try function(named: "main.\(name)(\(parameters))", in: module).text
            #expect(text.contains("captures(none)") == capturesNone)
        }
    }

    @Test(arguments: ["Torch(id: 1)", "Crate(all: .init(repeating: 1))"])
    func `a 'deinit' takes its value by the address it lies at, with no copy`(value: String) throws {
        // A Torch is one scalar, and a Crate is too large for registers.
        let source = """
            struct Torch(let id: Int) { deinit { print(id) } }
            struct Crate(let all: [20 of Int]) { deinit { print(all[0]) } }
            func main() { _ = \(value) }
            """
        try withEmitted(executable(source)) { module in
            let type = try #require(value.split(separator: "(").first)
            let ending = try function(named: "main.\(type).deinit", in: module)
            #expect(ending.type.parameters.map(\.text) == ["ptr"])
            #expect(!ending.text.contains("noalias"))

            // Nothing moves on the way to it either.
            let destroying = try function(named: "main.\(type).destroy", in: module)
            #expect(instructions(.allocate, in: destroying).isEmpty)
            #expect(instructions(.load, in: destroying).isEmpty)
            #expect(!destroying.text.contains("memcpy"))
        }
    }

    @Test(arguments: [
        ("Pin.deinit", false), ("Pin.destroy", false),
        ("Board.destroy", false), ("takesBoard(_: Board)", false),
        ("Frame.deinit", false), ("Frame.destroy", false), ("takesFrame(_: Frame)", false),
        ("Bare.deinit", true), ("Bare.destroy", true), ("takesBare(_: Bare)", true),
    ])
    func `the code that destroys a value declares that it captures no address only where no 'deinit' may keep one`(
        name: String,
        capturesNone: Bool,
    ) throws {
        // Only a Pin's `deinit` takes an address. A Board holds a Pin, and a Frame has a `deinit` of its own besides.
        let source = """
            struct Pin(let id: Int) { deinit { _ = unsafe ptr(to: id) } }
            struct Board(let pin: Pin, let width: Int, let height: Int)
            struct Frame(let board: Board) { deinit {} }
            struct Bare(let width: Int, let height: Int, let depth: Int) { deinit {} }
            func takesBoard(_ board: Board) { consume board }
            func takesFrame(_ frame: Frame) { consume frame }
            func takesBare(_ bare: Bare) { consume bare }
            """
        try withEmitted(ownedProgram(source)) { module in
            let text = try function(named: "main.\(name)", in: module).text
            let signature = try #require(text.split(separator: "\n").first { $0.hasPrefix("define") })
            #expect(signature.contains("captures(none)") == capturesNone)
        }
    }

    /// The structs the tests pass: a Pair of two scalars, a Trio and a Nested of three, a Holder of a Trio, a Flags
    /// of two Bools, and an Ints of two Ints.
    private let structs = """

        struct Pair(var flag: Bool, var count: Int)
        struct Trio(var a: Int, var b: Int, var c: Bool)
        struct Holder(var trio: Trio, var flag: Bool)
        struct Flags(var a: Bool, var b: Bool)
        struct Nested(var flag: Bool, var flags: Flags)
        struct Ints(var a: Int, var b: Int)
        """

    /// The attributes of a large result's slot, and of a large borrowed argument's place, as LLVM IR writes them.
    private let resultSlot = "ptr dead_on_unwind noalias writable sret(%Trio) align 8"
    private let borrowedPlace = "ptr noalias noundef nonnull readonly align 8 captures(none) dereferenceable(24)"

    /// A program whose `main` passes `value`, a value of the type `type` names, to `relay(_:)`, which returns a copy
    /// of the borrowed argument it is passed.
    private func relaying(_ type: String, _ value: String) -> String {
        """
        func main() {
            let value = \(value)
            _ = relay(&value)
        }
        func relay(_ value: &\(type)) -> \(type) {
            copy value
        }
        """
    }

    /// `make()`, which builds a Trio and returns it.
    private let making = """

        func make() -> Trio {
            Trio(a: 1, b: 2, c: true)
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

    @Test func `how an array passes is decided without a list of its scalars`() throws {
        // An array of 10^17 arrays of three Trios splits into 9 * 10^17 scalars, more than any host's memory holds.
        let huge = RayoType.array(count: 100_000_000_000_000_000, element: .array(count: 3, element: trioType))
        try withModes { mode in
            #expect(mode(.borrowed, huge) == .callerPlace([
                .noAlias, .readOnly, .capturesNone, .noUndef, .nonNull,
                .dereferenceable(7_200_000_000_000_000_000), .align(8),
            ]))
        }
    }

    @Test func `an array of values with no scalars passes in none, found without a visit to each element`() throws {
        // The Empties split into no scalars, so the array is small, and a walk of each of them would never end.
        try withModes { mode in
            #expect(mode(.borrowed, .array(count: 9_223_372_036_854_775_807, element: emptyType)) == .direct([]))
        }
    }

    @Test(arguments: [false, true])
    func `a pointer that passes an argument outlives the call only where the function may keep its address`(
        keepsAddresses: Bool,
    ) throws {
        // Take each way that an argument passes as a pointer.
        let lent = [(ParameterConvention.mutable, RayoType.int), (.borrowed, trioType), (.owned, trioType)]
        let parameters = lent.map { FunctionParameter(label: nil, convention: $0, type: $1) }

        // A pointer that doesn't outlive the call says so, and says the rest whichever it is.
        let captures: [Attribute] = keepsAddresses ? [] : [.capturesNone]
        let int: [Attribute] = captures + [.noUndef, .nonNull, .dereferenceable(8), .align(8)]
        let trio: [Attribute] = captures + [.noUndef, .nonNull, .dereferenceable(24), .align(8)]
        try withProgramModule(for: .debug) { programModule in
            let lowering = SignatureLowering(types: LLVMTypes(table, in: programModule.emitter.context))
            let signature = lowering.lower(
                parameters,
                returning: .void,
                keepingAddressOf: { _ in keepsAddresses },
                in: programModule.emitter.context,
            )
            #expect(signature.parameters == [
                .callerPlace([.noAlias] + int),
                .callerPlace([.noAlias, .readOnly] + trio),
                .filledSlot([.noAlias] + trio),
            ])
        }
    }

    /// A Trio of two Ints and a Bool, which splits into three scalars, and an Empty, which splits into none.
    private let table = TypeTable(structs: [
        StructType(name: "Trio", fields: [
            Field(name: "a", kind: .var, type: .int),
            Field(name: "b", kind: .var, type: .int),
            Field(name: "c", kind: .var, type: .bool),
        ]),
        StructType(name: "Empty", fields: []),
    ])

    private var trioType: RayoType { .named(.structure(StructID(module: .main, index: 0, name: "Trio"))) }
    private var emptyType: RayoType { .named(.structure(StructID(module: .main, index: 1, name: "Empty"))) }

    /// Runs `body` with a function that says how a parameter of a convention and a type passes, under Rayo's
    /// convention, in a function that takes it alone, returns nothing and keeps no address, in a program whose structs
    /// are `table`'s.
    private func withModes(_ body: ((ParameterConvention, RayoType) -> ParameterPassing) throws -> Void) throws {
        try withProgramModule(for: .debug) { programModule in
            let lowering = SignatureLowering(types: LLVMTypes(table, in: programModule.emitter.context))
            try body { convention, type in
                let parameter = FunctionParameter(label: nil, convention: convention, type: type)
                let signature = lowering.lower(
                    [parameter],
                    returning: .void,
                    keepingAddressOf: { _ in false },
                    in: programModule.emitter.context,
                )
                return signature.parameters[0]
            }
        }
    }
}
