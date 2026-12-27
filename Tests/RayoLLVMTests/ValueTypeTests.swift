@testable import RayoLLVM
import RayoCheckedModule
import Testing

@Suite("The LLVM types of values")
struct ValueTypeTests {
    @Test func `a zero length array passes no scalars even when its element contains many`() throws {
        try withTypes(of: []) { types in
            let element = RayoType.array(count: 1024, element: .int)
            #expect(types.smallValueScalars(of: .array(count: 0, element: element)) == [])
        }
    }

    @Test func `an enum with a payload never splits into scalars, even where its tag and payload are only two`()
        throws {
        // Make an enum whose one case holds an Int.
        let maybe = EnumType(name: "Maybe", cases: [EnumCase(name: "some", payload: [PayloadValue(type: .int)])])
        let type = RayoType.named(.structure(StructID(module: .main, index: 0, name: "Maybe")))

        // An array of one Maybe holds it, and one of none holds nothing.
        try withTypes(in: TypeTable(entries: [.enumeration(maybe)])) { types in
            #expect(types.smallValueScalars(of: type) == nil)
            #expect(types.smallValueScalars(of: .array(count: 1, element: type)) == nil)
            #expect(types.smallValueScalars(of: .array(count: 0, element: type)) == [])
        }
    }

    @Test func `an enum without payloads splits into its tag alone`() throws {
        // Make an enum of two cases that hold nothing.
        let mode = EnumType(name: "Mode", cases: [EnumCase(name: "on"), EnumCase(name: "off")])
        let type = RayoType.named(.structure(StructID(module: .main, index: 0, name: "Mode")))

        // Its one scalar is the tag, which a byte holds.
        try withTypes(in: TypeTable(entries: [.enumeration(mode)])) { types in
            #expect(types.smallValueScalars(of: type) == [Scalar(steps: [.tag], type: .scalar(.uint8))])
        }
    }

    @Test func `overlapping payloads of an enum share one LLVM element at each byte offset`() throws {
        // Make an enum with a case of a Bool and an Int, and one of an Int.
        let state = EnumType(
            name: "State",
            cases: [
                EnumCase(name: "pair", payload: [PayloadValue(type: .bool), PayloadValue(type: .int)]),
                EnumCase(name: "single", payload: [PayloadValue(type: .int)]),
            ],
        )
        let id = StructID(module: .main, index: 0, name: "State")

        // Both Ints start after the tag, and the Bool after them.
        try withTypes(in: TypeTable(entries: [.enumeration(state)])) { types in
            let parts = types.parts(ofEnum: id)
            #expect(parts.tag.element == 0)
            #expect(parts.payloads.map { $0.map(\.element) } == [[2, 1], [1]])
            #expect(types.llvmType(.named(.structure(id))).text ==
                "%State = type <{ [8 x i8], [8 x i8], [8 x i8] }>")
        }
    }

    @Test(arguments: [(RayoType.int, UInt32(64)), (RayoType.bool, UInt32(1))])
    func `an Int is held in a 64-bit integer, and a Bool in a 1-bit one`(
        type: consuming RayoType,
        width: consuming UInt32,
    ) throws {
        let (held, expected) = (type, width)
        try withTypes(of: []) { types in
            #expect(types.llvmType(held).integerWidth == expected)
        }
    }

    @Test func `a Float and a Double are LLVM's float and double`() throws {
        try withTypes(of: []) { types in
            #expect(types.llvmType(.scalar(.float)).text == "float")
            #expect(types.llvmType(.scalar(.double)).text == "double")
            #expect(types.smallValueScalars(of: .scalar(.float)) == [Scalar(steps: [], type: .scalar(.float))])
        }
    }

    @Test func `a function that returns nothing returns LLVM's void`() throws {
        try withTypes(of: []) { types in
            #expect(types.llvmType(.void).isVoid)
        }
    }

    @Test func `a struct is held in a packed struct of its fields in layout order, padded at its end`() throws {
        // A Bool, an Int and a Bool lie as the Int, then the Bools, then 6 bytes that pad the struct to 16.
        let pair = StructType(
            name: "Pair",
            fields: [
                Field(name: "flag", kind: .var, type: .bool),
                Field(name: "count", kind: .var, type: .int),
                Field(name: "other", kind: .var, type: .bool),
            ],
        )

        // Check the element each lies in.
        try withTypes(of: [pair]) { types in
            let llvmType = types.llvmType(.named(.structure(StructID(module: .main, index: 0, name: "Pair"))))
            #expect(llvmType.text == "%Pair = type <{ i64, i1, i1, [6 x i8] }>")
        }
    }

    @Test func `a struct may hold a struct declared after it`() throws {
        // Make a struct whose field is of the second.
        let innerType = RayoType.named(.structure(StructID(module: .main, index: 1, name: "Inner")))
        let outer = StructType(name: "Outer", fields: [Field(name: "inner", kind: .var, type: innerType)])
        let inner = StructType(name: "Inner", fields: [Field(name: "count", kind: .var, type: .int)])

        // Its LLVM type holds the second's.
        try withTypes(of: [outer, inner]) { types in
            let llvmType = types.llvmType(.named(.structure(StructID(module: .main, index: 0, name: "Outer"))))
            #expect(llvmType.text == "%Outer = type <{ %Inner }>")
        }
    }

    @Test func `a struct's LLVM type is made once, however often it is asked for`() throws {
        // Make a struct.
        let pair = StructType(name: "Pair", fields: [Field(name: "count", kind: .var, type: .int)])

        // Ask for its LLVM type twice.
        try withTypes(of: [pair]) { types in
            let pairType = RayoType.named(.structure(StructID(module: .main, index: 0, name: "Pair")))
            #expect(types.llvmType(pairType) == types.llvmType(pairType))
        }
    }

    @Test func `an array is held in an LLVM array of its element's type, and a struct holds it in its layout order`()
        throws {
        // Make a struct with an array of Bools and one of Ints, which are aligned more strictly.
        let grid = StructType(
            name: "Grid",
            fields: [
                Field(name: "bits", kind: .var, type: .array(count: 3, element: .bool)),
                Field(name: "counts", kind: .var, type: .array(count: 2, element: .int)),
            ],
        )

        // Check an array of the struct, and the struct.
        try withTypes(of: [grid]) { types in
            let gridType = RayoType.named(.structure(StructID(module: .main, index: 0, name: "Grid")))
            #expect(types.llvmType(.array(count: 2, element: .array(count: 3, element: gridType))).text ==
                "[2 x [3 x %Grid]]")
            #expect(types.llvmType(gridType).text == "%Grid = type <{ [2 x i64], [3 x i1], [5 x i8] }>")
        }
    }

    @Test func `an array that takes no memory is held in an LLVM array of no elements, whatever its count`() throws {
        // Make a struct that takes no memory, and one that holds an Int beside a very long array of them.
        let emptyType = RayoType.named(.structure(StructID(module: .main, index: 0, name: "Empty")))
        let empties = RayoType.array(count: .max, element: emptyType)
        let holder = StructType(
            name: "Holder",
            fields: [
                Field(name: "count", kind: .var, type: .int),
                Field(name: "empties", kind: .var, type: empties),
            ],
        )

        // Check the array, an array of it, and the struct.
        try withTypes(of: [StructType(name: "Empty", fields: []), holder]) { types in
            let holderType = RayoType.named(.structure(StructID(module: .main, index: 1, name: "Holder")))
            #expect(types.llvmType(empties).text == "[0 x %Empty]")
            #expect(types.llvmType(.array(count: 3, element: empties)).text == "[0 x [0 x %Empty]]")
            #expect(types.llvmType(holderType).text == "%Holder = type <{ i64, [0 x i8] }>")
        }
    }

    @Test func `a field that takes no memory is an element of no bytes, whatever its type holds`() throws {
        // Make a struct that takes no memory, one of two of it, and one that holds an Int beside the second.
        func field(_ name: String, _ type: RayoType) -> Field { Field(name: name, kind: .var, type: type) }
        let emptyType = RayoType.named(.structure(StructID(module: .main, index: 0, name: "Empty")))
        let pairType = RayoType.named(.structure(StructID(module: .main, index: 1, name: "Pair")))
        let pair = StructType(name: "Pair", fields: [field("a", emptyType), field("b", emptyType)])
        let holder = StructType(name: "Holder", fields: [field("count", .int), field("pair", pairType)])

        // Neither struct's LLVM type leads to what its empty fields hold.
        try withTypes(of: [StructType(name: "Empty", fields: []), pair, holder]) { types in
            let holderType = RayoType.named(.structure(StructID(module: .main, index: 2, name: "Holder")))
            #expect(types.llvmType(pairType).text == "%Pair = type <{ [0 x i8], [0 x i8] }>")
            #expect(types.llvmType(holderType).text == "%Holder = type <{ i64, [0 x i8] }>")
        }
    }

    @Test func `a value is aligned as its type is, a struct as its most-aligned field`() throws {
        // Make a struct that holds an Int, and one of Bools alone.
        let pair = StructType(
            name: "Pair",
            fields: [
                Field(name: "flag", kind: .var, type: .bool),
                Field(name: "count", kind: .var, type: .int),
            ],
        )
        let flags = StructType(
            name: "Flags",
            fields: [
                Field(name: "a", kind: .var, type: .bool),
                Field(name: "b", kind: .var, type: .bool),
            ],
        )

        // Check two scalars and both structs.
        try withTypes(of: [pair, flags]) { types in
            #expect(types.alignment(of: .int) == 8)
            #expect(types.alignment(of: .bool) == 1)
            #expect(types.alignment(of: .named(.structure(StructID(module: .main, index: 0, name: "Pair")))) == 8)
            #expect(types.alignment(of: .named(.structure(StructID(module: .main, index: 1, name: "Flags")))) == 1)
        }
    }

    /// Runs `body` on the LLVM types of a program whose structs are `structs`, made in a new module for the host.
    private func withTypes(of structs: consuming [StructType], _ body: borrowing (LLVMTypes) throws -> Void) throws {
        try withTypes(in: TypeTable(structs: structs), body)
    }

    /// Runs `body` on the LLVM types of a program whose types are `table`'s, made in a new module for the host.
    private func withTypes(in table: borrowing TypeTable, _ body: borrowing (LLVMTypes) throws -> Void) throws {
        let table = copy table
        try withProgramModule(for: .debug) { programModule in
            try body(LLVMTypes(table, in: programModule.emitter.context))
        }
    }
}
