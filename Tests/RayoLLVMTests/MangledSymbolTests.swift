import LLVM
import RayoCheckedModule
import RayoIR
import RayoLoweringTestSupport
@testable import RayoLLVM
import Testing

/// A struct of the program's module, which the symbols of its members start with.
private let fraction = RayoType.named(.structure(StructID(module: .main, index: 0, name: "Fraction")))
/// Another struct of the program's module, which the members that it adds to other modules' types take.
private let torch = RayoType.named(.structure(StructID(module: .main, index: 1, name: "Torch")))

/// A program whose `move` takes a struct, a scalar, an array and a pointer, whose struct has a static function and a
/// method, and which prints through each of std's prints.
private let program = """
    func main() {
        let u: UInt = 2
        print(1)
        print(u)
        print(true)
        var byte: Int8 = 1
        var buffer: [3 of *Int8] = .init(repeating: unsafe ptr(to: byte))
        let pair = Pair(a: 1, b: 2)
        move(&pair, to: mutable buffer)
        Pair.make()
        pair.make()
    }
    struct Pair(var a: Int, var b: Int) {
        static func make() {}
        func make() {
            print(self.a)
        }
    }
    func move(_ pair: &Pair, to buffer: mutable &[3 of *Int8]) {
        print(pair.a)
        _ = buffer[0]
    }
    """

/// A program whose `main` calls a function of each signature that `symbol(of:)` is asked about, among them the static
/// functions and methods of the structs `Pair` and `Other`. Its own `print`s leave std's `print` of an Int to a std
/// function, `printInStd`, to call.
private let signatures = """
    func main() {
        var n = 1
        var p = Pair(a: 1, b: 2)
        var q = Pair(a: 3, b: 4)
        var int32: Int32 = 1
        var int8: Int8 = 1
        var ints: [2 of Int] = [1, 2]
        printInStd()
        print(1)
        print(true)
        f(a: 1)
        f(b: 1)
        f(1)
        f(&n)
        f(mutable n)
        f(ab: 1, 1)
        f(a: 1, b: 1)
        f(Pair(a: 1, b: 2), Pair(a: 1, b: 2))
        f(Pair(a: 1, b: 2), [Pair(a: 1, b: 2)])
        f(_x: [], in: unsafe ptr(to: int32))
        f(1, 2, 3, 4, 5, 6, 7, 8)
        f(1, true)
        f(1, 2)
        f(1, by: &p)
        var buffer: [3 of *Int8] = .init(repeating: unsafe ptr(to: int8))
        move(&p, to: mutable buffer)
        swap(mutable p, mutable q)
        g([1, 2], [3, 4], unsafe ptr(to: ints))
        e(.init(repeating: []))
        make()
        Pair.make()
        Pair.make(a: 1)
        Pair.make(self: p)
        Pair.add(&p)
        Other.make()
        p.make()
        p.take(1)
        let other = Other()
        other.make()
        let float: Float = 1
        h(float)
        h(1.5)
        _ = Torch()
    }
    struct Pair(var a: Int, var b: Int) {
        static func make() {}
        static func make(a: Int) {}
        static func make(self p: &Pair) {}
        static func add(_ x: &Pair) {}
        func make() {}
        mutating func take(_ x: Int) {}
    }
    struct Torch {
        deinit {}
    }
    struct Other {
        static func make() {}
        func make() {}
    }
    func make() {}
    func print(_ x: Int) {}
    func print(_ x: Bool) {}
    func f(a: Int) {}
    func f(b: Int) {}
    func f(_ x: Int) {}
    func f(_ x: &Int) {}
    func f(_ x: mutable &Int) {}
    func f(ab: Int, _ x: Int) {}
    func f(a: Int, b: Int) {}
    func f(_ x: Pair, _ y: Pair) {}
    func f(_ x: Pair, _ y: [1 of Pair]) {}
    func f(_x x: [0 of [2 of *Pair]], in y: *Int32) {}
    func f(_ a: Int8, _ b: Int16, _ c: Int32, _ d: Int64, _ e: UInt8, _ f: UInt16, _ g: UInt32, _ h: UInt64) {}
    func f(_ x: UInt, _ y: Bool) {}
    func f(_ x: Int8, _ y: UInt64) {}
    func f(_ x: Int, by y: &Pair) {}
    func move(_ pair: &Pair, to buffer: mutable &[3 of *Int8]) {}
    func h(_ x: Float) {}
    func h(_ x: Double) {}
    func swap(_ x: mutable &Pair, _ y: mutable &Pair) {}
    func g(_ x: [2 of Int], _ y: [2 of Int], _ z: *[2 of Int]) {}
    func e(_ x: [18446744073709551615 of [0 of Int]]) {}
    """

@Suite("The symbol each Rayo function is emitted under")
struct MangledSymbolTests {
    @Test func `an explicit self label and an implicit receiver identify different functions`() throws {
        let source = """
            struct Pair(let n: Int) {
                static func make(self p: &Pair) -> Int { p.n + 1 }
                func make() -> Int { self.n }
                func add(self other: &Pair) -> Int { self.n + other.n }
            }
            func main() {
                let p = Pair(n: 3)
                let q = Pair(n: 7)
                print(p.make())
                print(Pair.make(self: p))
                print(p.add(self: q))
            }
            """
        let result = try run(source)
        #expect(result.printed == "3\n4\n10\n")
        #expect(result.panic == nil)
    }

    @Test func `every Rayo function has a mangled symbol, the program's main and std's among them`() throws {
        try withEmitted(try executable(program)) { module in
            let names = Set(module.functions.map(\.name))
            #expect(names.isSuperset(of: [
                ".Y4mainF4mainE",
                ".Y4mainF4move0RNB_4PairE2toWN3std5ArrayINBq_7PointerINBq_4Int8EEEK3_EEE",
                ".YN4main4PairES4makeE",
                ".YN4main4PairEM4make4selfRB_E",
                ".Y3stdF5print0NB_3IntEE",
                ".Y3stdF5print0NB_4UIntEE",
                ".Y3stdF5print0NB_4BoolEE",
            ]))
            // No function keeps its qualified name as its symbol.
            #expect(names.allSatisfy { !$0.contains("(") })
        }
    }

    @Test func `the program's main is the one the runtime runs, under the runtime's own name for it`() throws {
        try withEmitted(try executable(program)) { module in
            let found = module.alias(named: RuntimeFunction.main.symbol)
            let alias = try #require(found)
            #expect(alias.aliasee.name == ".Y4mainF4mainE")
        }
    }

    @Test(arguments: [
        // Two modules' functions of one name.
        ("main.print(_: Int)", "std.print(_: Int)"),
        // Overloads of one name, by type and by label.
        ("main.print(_: Int)", "main.print(_: Bool)"),
        ("main.h(_: Float)", "main.h(_: Double)"),
        ("main.f(a: Int)", "main.f(b: Int)"),
        // Overloads by how a parameter takes its argument.
        ("main.f(_: Int)", "main.f(_: &Int)"),
        ("main.f(_: &Int)", "main.f(_: mutable &Int)"),
        // A label that one parameter writes, and the next would take as its own.
        ("main.f(ab: Int, _: Int)", "main.f(a: Int, b: Int)"),
        // A repeated type and a type spelled once.
        ("main.f(_: Pair, _: Pair)", "main.f(_: Pair, _: [1 of Pair])"),
        // A struct's static function and a program's function of one name, and two structs' static functions.
        ("main.make()", "main.Pair.make()"),
        ("main.Pair.make()", "main.Other.make()"),
        // A method's receiver and a static function's first argument can share the same label and type.
        ("main.Pair.make(self: &Pair)", "static main.Pair.make(self: &Pair)"),
        ("main.Pair.make(self: &Pair)", "main.Pair.make()"),
        ("main.Pair.make(self: &Pair)", "main.Other.make(self: &Other)"),
    ])
    func `two functions the language tells apart are two symbols`(first: String, second: String) throws {
        #expect(try symbol(of: first) != symbol(of: second))
    }

    @Test func `a symbol starts with a '.', which no identifier holds, and then holds only letters, digits and '_'`()
        throws {
        let symbols = [
            try symbol(of: "main.move(_: &Pair, to: mutable &[3 of *Int8])"),
            try symbol(of: "main.print(_: Bool)"),
            try symbol(of: "main.Pair.add(_: &Pair)"),
            try symbol(of: "main.f(_x: [0 of [2 of *Pair]], in: *Int32)"),
            try symbol(of: "main.f(_: Int8, _: Int16, _: Int32, _: Int64, _: UInt8, _: UInt16, _: UInt32, _: UInt64)"),
        ]
        let allowed = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_")
        #expect(symbols.allSatisfy { $0.first == "." && $0.dropFirst().allSatisfy(allowed.contains) })
    }

    @Test(arguments: [
        ("main.main()", ".Y4mainF4mainE"),
        ("static main.Pair.make(self: &Pair)", ".YN4main4PairES4make4selfRB_E"),
        ("std.print(_: Int)", ".Y3stdF5print0NB_3IntEE"),
        // Every type is spelled by its module and its name: a scalar, an array and a pointer as std's types.
        ("main.f(_: UInt, _: Bool)", ".Y4mainF1f0N3std4UIntE0NB9_4BoolEE"),
        ("main.f(_: Int8, _: UInt64)", ".Y4mainF1f0N3std4Int8E0NB9_6UInt64EE"),
        ("main.h(_: Float)", ".Y4mainF1h0N3std5FloatEE"),
        ("main.h(_: Double)", ".Y4mainF1h0N3std6DoubleEE"),
        ("main.f(_: Int, by: &Pair)", ".Y4mainF1f0N3std3IntE2byRNB_4PairEE"),
        (
            "main.move(_: &Pair, to: mutable &[3 of *Int8])",
            ".Y4mainF4move0RNB_4PairE2toWN3std5ArrayINBq_7PointerINBq_4Int8EEEK3_EEE",
        ),
        // A struct or an array spelled again is a back-reference to where the symbol spelled it first.
        ("main.swap(_: mutable &Pair, _: mutable &Pair)", ".Y4mainF4swap0WNB_4PairE0WBc_E"),
        (
            "main.g(_: [2 of Int], _: [2 of Int], _: *[2 of Int])",
            ".Y4mainF1g0N3std5ArrayINB9_3IntEK2_EE0B8_0NB9_7PointerIB8_EEE",
        ),
        // An array whose elements take no memory may have as many as a UInt counts.
        (
            "main.e(_: [18446744073709551615 of [0 of Int]])",
            ".Y4mainF1e0N3std5ArrayINB9_5ArrayINB9_3IntEK0_EEK18446744073709551615_EEE",
        ),
        // A static function is spelled after its struct, which a parameter of its type refers back to.
        ("main.Pair.make(a: Int)", ".YN4main4PairES4make1aN3std3IntEE"),
        ("main.Pair.add(_: &Pair)", ".YN4main4PairES3add0RB_E"),
        // A method's receiver is its first parameter, which refers back to its struct.
        ("main.Pair.take(self: mutable &Pair, _: Int)", ".YN4main4PairEM4take4selfWB_0N3std3IntEE"),
        // A type has one `deinit`, which a letter names.
        ("main.Torch.deinit", ".YN4main5TorchED"),
    ])
    func `a function's symbol spells its module, name and parameters, and demangles to its qualified name`(
        qualifiedName: String, symbol expected: String,
    ) throws {
        #expect(try symbol(of: qualifiedName) == expected)
        #expect(Demangler.qualifiedName(of: expected) == qualifiedName)
    }

    @Test func `a symbol spells a keyword that is a name without its backticks`() throws {
        let source = """
            struct `struct`(let `in`: Int) {
                func `deinit`(`for`: Int) { print(`for`) }
                deinit { print(`in`) }
            }
            func `init`(_ `let`: &`struct`) { print(`let`.in) }
            func main() {
                let `let` = `struct`(in: 1)
                `init`(&`let`)
                `let`.`deinit`(for: 2)
            }
            """
        try withEmitted(try executable(source)) { module in
            let symbols = Set(module.functions.map(\.name))
            #expect(symbols.isSuperset(of: [
                ".Y4mainF4init0RNB_6structEE", ".YN4main6structEM6deinit4selfRB_3forN3std3IntEE", ".YN4main6structED",
                ".YN4main6structEX",
            ]), "\(symbols)")
        }

        // A symbol reads back as the word that it holds, and a function called `init` in its backticks.
        let method = ".YN4main6structEM6deinit4selfRB_3forN3std3IntEE"
        #expect(Demangler.qualifiedName(of: method) == "main.struct.deinit(self: &struct, for: Int)")
        #expect(Demangler.qualifiedName(of: ".Y4mainF4init0RNB_6structEE") == "main.`init`(_: &struct)")
    }

    @Test(arguments: [
        ("init", FunctionOwner.initializer(of: fraction), ".YN4main8FractionEI3numN3std3IntEE",
         "main.Fraction.init(num: Int)"),
        ("`init`", .staticFunction(of: fraction), ".YN4main8FractionES4init3numN3std3IntEE",
         "main.Fraction.`init`(num: Int)"),
    ])
    func `an initializer and a static function called 'init' have two symbols, each read back as it is written`(
        name: String,
        owner: FunctionOwner,
        symbol: String,
        qualifiedName: String,
    ) {
        let function = FunctionDeclaration(
            ownName: name,
            module: .main,
            parameters: [FunctionParameter(label: "num", convention: .owned, type: .int)],
            result: fraction,
            kind: .written,
            owner: owner,
        )
        #expect(function.qualifiedName == qualifiedName)
        #expect(Mangler.symbol(of: function) == symbol)
        #expect(Demangler.qualifiedName(of: symbol) == qualifiedName)
    }

    @Test(arguments: [
        // A member that the type's own module declares, as std's own does for Int.
        ("capped", FunctionOwner.method(of: .int), .std, ".YN3std3IntEM6capped4selfRB_2toB_E",
         "std.Int.capped(self: &Int, to: Int)"),
        ("capped", .staticFunction(of: .int), .std, ".YN3std3IntES6capped4selfRB_2toB_E",
         "static std.Int.capped(self: &Int, to: Int)"),
        // The same members, declared by another module.
        ("capped", .method(of: .int), .main, ".YN3std3IntEE4mainM6capped4selfRB_2toB_E",
         "main.std.Int.capped(self: &Int, to: Int)"),
        ("capped", .staticFunction(of: .int), .main, ".YN3std3IntEE4mainS6capped4selfRB_2toB_E",
         "static main.std.Int.capped(self: &Int, to: Int)"),
        ("init", .initializer(of: .int), .main, ".YN3std3IntEE4mainI4selfRB_2toB_E",
         "main.std.Int.init(self: &Int, to: Int)"),
    ] as [(String, FunctionOwner, ModuleName, String, String)])
    func `a member is spelled after its type, and after the module that declares it where that isn't the type's`(
        name: String,
        owner: FunctionOwner,
        module: ModuleName,
        symbol: String,
        qualifiedName: String,
    ) {
        let function = FunctionDeclaration(
            ownName: name,
            module: module,
            parameters: [
                FunctionParameter(label: "self", convention: .borrowed, type: .int),
                FunctionParameter(label: "to", convention: .owned, type: .int),
            ],
            result: .int,
            kind: .written,
            owner: owner,
        )
        #expect(function.qualifiedName == qualifiedName)
        #expect(Mangler.symbol(of: function) == symbol)
        #expect(Demangler.qualifiedName(of: symbol) == qualifiedName)
    }

    @Test(arguments: [
        // The type's element is of the module that adds the member.
        (RayoType.array(count: 2, element: torch), [], ".YN3std5ArrayIN4main5TorchEK2_EEEBc_M3hit4selfRB_E",
         "main.std.[2 of Torch].hit(self: &[2 of Torch])"),
        // A parameter's type is of the module that adds the member.
        (.int, [FunctionParameter(label: "by", convention: .owned, type: torch)],
         ".YN3std3IntEE4mainM3hit4selfRB_2byNBa_5TorchEE", "main.std.Int.hit(self: &Int, by: Torch)"),
    ] as [(RayoType, [FunctionParameter], String, String)])
    func `the module that adds a member to another's type refers back, and is referred back to, as any module is`(
        type: RayoType,
        parameters: [FunctionParameter],
        symbol: String,
        qualifiedName: String,
    ) {
        let function = FunctionDeclaration(
            ownName: "hit",
            module: .main,
            parameters: [FunctionParameter(label: "self", convention: .borrowed, type: type)] + parameters,
            result: .int,
            kind: .written,
            owner: .method(of: type),
        )
        #expect(function.qualifiedName == qualifiedName)
        #expect(Mangler.symbol(of: function) == symbol)
        #expect(Demangler.qualifiedName(of: symbol) == qualifiedName)
    }

    @Test func `an extension's member names its module where another declares the type, and only there`() throws {
        let source = """
            struct Torch(let id: Int)
            extension Torch { func hit() { print(id) } }
            extension Int { func hit() { print(self) } }
            func main() {
                Torch(id: 1).hit()
                (2).hit()
            }
            """
        try withEmitted(try executable(source)) { module in
            let symbols = Set(module.functions.map(\.name))
            #expect(symbols.isSuperset(of: [".YN4main5TorchEM3hit4selfRB_E", ".YN3std3IntEE4mainM3hit4selfRB_E"]))
        }
    }

    @Test func `the functions that destroy values are spelled after their type, and demangle to its name and theirs`()
        throws {
        // Each type that has something to destroy has a function for it, and a type's `deinit` is one of its own.
        let source = """
            struct Torch(let id: Int) { deinit { print(id) } }
            struct Pair(var a: Torch, var b: Torch)
            enum Slot { case full(Torch), empty }
            func main() {
                _ = Pair(a: Torch(id: 1), b: Torch(id: 2))
                _ = Slot.full(Torch(id: 3))
                _ = [[Torch(id: 4), Torch(id: 5)]]
            }
            """
        let expected = [
            ".YN4main5TorchED": "main.Torch.deinit",
            ".YN4main5TorchEX": "main.Torch.destroy",
            ".YN4main4PairEX": "main.Pair.destroy",
            ".YN4main4SlotEX": "main.Slot.destroy",
            ".YN3std5ArrayIN4main5TorchEK2_EEX": "std.[2 of Torch].destroy",
            ".YN3std5ArrayINB0_5ArrayIN4main5TorchEK2_EEK1_EEX": "std.[1 of [2 of Torch]].destroy",
        ]
        try withEmitted(try executable(source)) { module in
            let ending = module.functions.map(\.name).filter { $0.hasPrefix(".YN") }
            #expect(Set(ending) == Set(expected.keys))
            #expect(ending.count == expected.count)
        }
        for (symbol, name) in expected {
            #expect(Demangler.qualifiedName(of: symbol) == name)
        }
    }

    @Test func `back-references outside the symbol are rejected before adjusting their offsets`() {
        // These base-62 numbers are Int64.max and Int64.max minus one.
        #expect(Demangler.qualifiedName(of: ".Y4mainF1f0BaZl8N0y58M7_E") == nil)
        #expect(Demangler.qualifiedName(of: ".Y4mainF1f0BaZl8N0y58M6_E") == nil)
    }

    @Test(arguments: [
        "", "main", ".Y", ".Y4main", "_Y4mainF4mainE", ".Y4mainF1fE0", ".Y4mainF1f0zE", ".Y9mainF1fE", ".Y04mainF1fE",
        // A back-reference must point at a production of the kind its place reads, which ends before the `B`.
        ".Y4mainF1f0B9_E", ".Y4mainF1f0B_E", ".Y4mainF1f0NBz_1SEE", ".YB_F1fE", ".Y4mainF1f0N3std5ArrayIB8_K1_EEE",
        // A list of generic arguments holds one at least.
        ".Y4mainF1f0N3std5ArrayIEEE",
        // A module's own function follows `F`, and a static function its struct and `S`, as a method follows its
        // struct and `M`.
        ".YN4main4PairEF1fE", ".Y4mainS1fE", ".Y4mainM1fE",
        // An initializer follows a type, has no name, and ends with `E`.
        ".Y4mainI0N3std3IntEE", ".YN4main4PairEI", ".YN4main4PairEI4init0N3std3IntEE",
        // A module that adds to a type follows the type and `E`, and what it adds follows the module.
        ".YN4main4PairEE3std", ".YN4main4PairEE3stdE", ".YN4main4PairEEM1fE", ".YN4main4PairEE3stdD",
        // That module is never the type's own, spelled out or referred back to.
        ".YN4main4PairEE4mainM1fE", ".YN4main4PairEEB0_M1fE",
        // What destroys values follows a type and ends the symbol.
        ".Y4mainD", ".Y4mainX", ".YN4main4PairEDE", ".YN4main4PairEX0E", ".YN4main4PairE",
    ])
    func `a name that isn't a symbol the scheme gives demangles to nothing`(name: String) {
        #expect(Demangler.qualifiedName(of: name) == nil)
    }
}

/// The symbol of the function `signatures` declares whose qualified name is `qualifiedName`, or of std's print it
/// names.
private func symbol(of qualifiedName: String) throws -> String {
    let prelude = try cPrintingPrelude(adding: "func printInStd() {\n    print(1)\n}")
    let declarations = try lowered(signatures, seeing: prelude).functions
    let function = try #require(declarations.ids.map { declarations[$0] }.first { $0.qualifiedName == qualifiedName })
    return Mangler.symbol(of: function)
}
