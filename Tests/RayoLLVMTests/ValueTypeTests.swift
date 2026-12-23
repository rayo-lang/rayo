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
        let maybe = StructType(
            name: "Maybe",
            fields: [
                Field(name: "tag", kind: .let, type: .scalar(.uint8)),
                Field(name: "count", kind: .var, type: .int),
            ],
            cases: [EnumCase(name: "some", labels: [nil], startingAt: 1)],
        )
        let id = StructID(index: 0, name: "Maybe", kind: .enumeration(hasPayload: true))
        let type = RayoType.named(.structure(id))

        // An array of one Maybe holds it, and one of none holds nothing.
        try withTypes(of: [maybe]) { types in
            #expect(types.smallValueScalars(of: type) == nil)
            #expect(types.smallValueScalars(of: .array(count: 1, element: type)) == nil)
            #expect(types.smallValueScalars(of: .array(count: 0, element: type)) == [])
        }
    }

    @Test func `overlapping enum fields share one LLVM element at each byte offset`() throws {
        let state = StructType(name: "State", fields: [
            Field(name: "tag", kind: .let, type: .scalar(.uint8)),
            Field(name: "flag", kind: .var, type: .bool),
            Field(name: "count", kind: .var, type: .int),
            Field(name: "other", kind: .var, type: .int),
        ], cases: [
            EnumCase(name: "pair", labels: [nil, nil], startingAt: 1),
            EnumCase(name: "single", labels: [nil], startingAt: 3),
        ])
        let id = StructID(index: 0, name: "State", kind: .enumeration(hasPayload: true))
        let type = RayoType.named(.structure(id))
        try withTypes(of: [state]) { types in
            #expect(types.fields(of: type).map(\.element) == [0, 2, 1, 1])
            #expect(types.llvmType(type).text == "%State = type <{ [8 x i8], [8 x i8], [8 x i8] }>")
        }
    }

    @Test(arguments: [(RayoType.int, UInt32(64)), (RayoType.bool, UInt32(1))])
    func `an Int is held in a 64-bit integer, and a Bool in a 1-bit one`(type: RayoType, width: UInt32) throws {
        try withTypes(of: []) { types in
            #expect(types.llvmType(type).integerWidth == width)
        }
    }

    @Test func `a function that returns nothing returns LLVM's void`() throws {
        try withTypes(of: []) { types in
            #expect(types.llvmType(.void).isVoid)
        }
    }

    @Test func `a struct is held in a packed struct of its fields in layout order, padded at its end`() throws {
        // A Bool, an Int and a Bool lie as the Int, then the Bools, then 6 bytes that pad the struct to 16.
        let pair = StructType(name: "Pair", fields: [
            Field(name: "flag", kind: .var, type: .bool),
            Field(name: "count", kind: .var, type: .int),
            Field(name: "other", kind: .var, type: .bool),
        ])

        try withTypes(of: [pair]) { types in
            let llvmType = types.llvmType(.named(.structure(StructID(index: 0, name: "Pair"))))
            #expect(llvmType.text == "%Pair = type <{ i64, i1, i1, [6 x i8] }>")
        }
    }

    @Test func `a struct may hold a struct declared after it`() throws {
        let outer = StructType(name: "Outer", fields: [
            Field(name: "inner", kind: .var, type: .named(.structure(StructID(index: 1, name: "Inner")))),
        ])
        let inner = StructType(name: "Inner", fields: [Field(name: "count", kind: .var, type: .int)])

        try withTypes(of: [outer, inner]) { types in
            let llvmType = types.llvmType(.named(.structure(StructID(index: 0, name: "Outer"))))
            #expect(llvmType.text == "%Outer = type <{ %Inner }>")
        }
    }

    @Test func `a struct's LLVM type is made once, however often it is asked for`() throws {
        let pair = StructType(name: "Pair", fields: [Field(name: "count", kind: .var, type: .int)])

        try withTypes(of: [pair]) { types in
            let pairType = RayoType.named(.structure(StructID(index: 0, name: "Pair")))
            #expect(types.llvmType(pairType) == types.llvmType(pairType))
        }
    }

    @Test func `an array is held in an LLVM array of its element's type, and a struct holds it in its layout order`()
        throws {
        let grid = StructType(name: "Grid", fields: [
            Field(name: "bits", kind: .var, type: .array(count: 3, element: .bool)),
            Field(name: "counts", kind: .var, type: .array(count: 2, element: .int)),
        ])

        try withTypes(of: [grid]) { types in
            let gridType = RayoType.named(.structure(StructID(index: 0, name: "Grid")))
            #expect(types.llvmType(.array(count: 2, element: .array(count: 3, element: gridType))).text ==
                "[2 x [3 x %Grid]]")
            #expect(types.llvmType(gridType).text == "%Grid = type <{ [2 x i64], [3 x i1], [5 x i8] }>")
        }
    }

    @Test func `a value is aligned as its type is, a struct as its most-aligned field`() throws {
        let pair = StructType(name: "Pair", fields: [
            Field(name: "flag", kind: .var, type: .bool), Field(name: "count", kind: .var, type: .int),
        ])
        let flags = StructType(name: "Flags", fields: [
            Field(name: "a", kind: .var, type: .bool),
            Field(name: "b", kind: .var, type: .bool),
        ])

        try withTypes(of: [pair, flags]) { types in
            #expect(types.alignment(of: .int) == 8)
            #expect(types.alignment(of: .bool) == 1)
            #expect(types.alignment(of: .named(.structure(StructID(index: 0, name: "Pair")))) == 8)
            #expect(types.alignment(of: .named(.structure(StructID(index: 1, name: "Flags")))) == 1)
        }
    }

    /// Runs `body` on the LLVM types of a program whose structs are `structs`, made in a new module for the host.
    private func withTypes(of structs: [StructType], _ body: (LLVMTypes) throws -> Void) throws {
        try withProgramModule(for: .debug) { programModule in
            try body(LLVMTypes(TypeTable(structs: structs), in: programModule.emitter.context))
        }
    }
}
