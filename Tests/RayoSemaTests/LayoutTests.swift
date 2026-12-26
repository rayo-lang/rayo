@testable import RayoCheckedModule
import RayoSema
import RayoSemaTestSupport
import RayoSyntax
import RayoSyntaxTestSupport
import Testing

struct LayoutTests {
    @Test func `the final padding of an enum must fit in memory`() {
        // Lay a word, which aligns the enum to 8, over a payload that ends past the last multiple of 8.
        let payloads = [
            [Layout(size: 8, alignment: 8)],
            [Layout(size: Int.max - 8, alignment: 1)],
        ]
        #expect(EnumLayout(tag: Layout(size: 1, alignment: 1), payloads: payloads) == nil)
    }

    @Test func `every payload of an enum starts at one offset after the tag, and arranges its values like a struct`()
        throws {
        // Lay out a case of a byte and a word, and one of 17 bytes.
        let byte = Layout(size: 1, alignment: 1)
        let word = Layout(size: 8, alignment: 8)
        let bytes = Layout(size: 17, alignment: 1)
        let result = try #require(EnumLayout(tag: byte, payloads: [[byte, word], [bytes]]))

        // Both payloads start at the first multiple of 8 after the tag.
        #expect(result.tagOffset == 0)
        #expect(result.payloadOffsets == [[16, 8], [8]])
        #expect(result.layout == Layout(size: 32, alignment: 8))
    }

    @Test func `an enum of cases without payloads takes its tag's memory alone`() throws {
        // Lay out a tag of two bytes, and two cases that hold nothing.
        let tag = Layout(size: 2, alignment: 2)
        let result = try #require(EnumLayout(tag: tag, payloads: [[], []]))

        // The payloads add nothing to the tag.
        #expect(result.payloadOffsets == [[], []])
        #expect(result.layout == tag)
    }

    @Test func `an enum must fit both the tag and its largest payload`() {
        // Lay out a payload that takes all the memory an Int counts, and so leaves none for the tag.
        let tag = Layout(size: 1, alignment: 1)
        let payload = Layout(size: Int.max, alignment: 1)
        #expect(EnumLayout(tag: tag, payloads: [[payload]]) == nil)
    }

    @Test func `an enum has no layout where a payload's later value would start past what an Int counts`() {
        // Lay out a case whose second value lies at its payload's last byte, and one that aligns the enum to 8.
        let byte = Layout(size: 1, alignment: 1)
        let payloads = [
            [Layout(size: Int.max - 1, alignment: 1), byte],
            [Layout(size: 8, alignment: 8)],
        ]
        #expect(EnumLayout(tag: byte, payloads: payloads) == nil)
    }

    @Test("a struct's fields lie in memory by decreasing alignment, fields of one alignment in declaration order")
    func layoutOrder() throws {
        let hit = try layout(of: "Hit", in: types("struct Hit(var crit: Bool, var damage: Int, let team: Bool)"))
        #expect(hit.layoutOrder == [1, 0, 2])
        #expect(hit.fieldOffsets == [8, 0, 9])
        #expect(hit.layout == Layout(size: 16, alignment: 8))
    }

    @Test("a struct field is laid out by its own struct's size and alignment, and the size rounds up to the alignment")
    func nested() throws {
        let table = try types("""
            struct Outer(var flag: Bool, var hit: Hit, var count: Int)
            struct Hit(var crit: Bool, var damage: Int, let team: Bool)
            """)

        // `hit`, of 16 bytes aligned to 8, and `count` come before `flag`, which pads the struct to 32.
        let outer = try layout(of: "Outer", in: table)
        #expect(outer.layoutOrder == [1, 2, 0])
        #expect(outer.fieldOffsets == [24, 0, 16])
        #expect(outer.layout == Layout(size: 32, alignment: 8))
    }

    @Test func `a struct whose body declares functions lies in memory as it does without them`() throws {
        // Lay out one struct with functions in its body, and one without.
        let functions = """
            struct Hit(var crit: Bool, var damage: Int, let team: Bool) {
                func isCritical() -> Bool { crit }
                mutating func double() { damage *= 2 }
                static func make() -> Self { Self(crit: false, damage: 1, team: true) }
            }
            """
        let plain = try layout(of: "Hit", in: types("struct Hit(var crit: Bool, var damage: Int, let team: Bool)"))
        let withBody = try layout(of: "Hit", in: types(functions))

        // Both lie alike.
        #expect(withBody.layoutOrder == plain.layoutOrder)
        #expect(withBody.fieldOffsets == plain.fieldOffsets)
        #expect(withBody.layout == plain.layout)
    }

    @Test func `a struct of no fields takes no memory, and adds none to the struct that holds it`() throws {
        let table = try types("struct E\nstruct W(var e: E, var b: Bool)\nstruct Bools(var a: Bool, var b: Bool)")
        #expect(try layout(of: "E", in: table).layout == Layout(size: 0, alignment: 1))
        #expect(try layout(of: "W", in: table).layout == Layout(size: 1, alignment: 1))
        #expect(try layout(of: "Bools", in: table).fieldOffsets == [0, 1])
    }

    @Test func `Int and Bool lie in memory as 8 and 1 bytes, each aligned to its size`() throws {
        let table = try types("")
        #expect(table.layout(of: .int) == Layout(size: 8, alignment: 8))
        #expect(table.layout(of: .bool) == Layout(size: 1, alignment: 1))
    }

    @Test func `a fixed-width integer lies in memory in the bytes its width fills, aligned to their count`() throws {
        let table = try types("")
        #expect(table.layout(of: .scalar(.int8)) == Layout(size: 1, alignment: 1))
        #expect(table.layout(of: .scalar(.uint16)) == Layout(size: 2, alignment: 2))
        #expect(table.layout(of: .scalar(.int32)) == Layout(size: 4, alignment: 4))
        #expect(table.layout(of: .scalar(.uint64)) == Layout(size: 8, alignment: 8))
    }

    @Test func `a Float takes 4 bytes and a Double 8, each aligned to its size, in a struct and an array too`() throws {
        let table = try types("struct Body(var speed: Float, var mass: Double, var drag: Float)")
        #expect(table.layout(of: .scalar(.float)) == Layout(size: 4, alignment: 4))
        #expect(table.layout(of: .scalar(.double)) == Layout(size: 8, alignment: 8))
        #expect(table.layout(of: .array(count: 3, element: .scalar(.float))) == Layout(size: 12, alignment: 4))
        #expect(try layout(of: "Body", in: table).fieldOffsets == [8, 0, 12])
        #expect(try layout(of: "Body", in: table).layout == Layout(size: 16, alignment: 8))
    }

    @Test func `fixed-width fields lie by decreasing alignment, and the struct pads to its widest`() throws {
        let layout = try layout(of: "Save", in: types("struct Save(var tag: UInt8, var hp: Int32, var level: Int16)"))
        #expect(layout.layoutOrder == [1, 2, 0])
        #expect(layout.fieldOffsets == [6, 0, 4])
        #expect(layout.layout == Layout(size: 8, alignment: 4))
    }

    @Test func `an array takes its count times its element's size, and is aligned as its element`() throws {
        let table = try types("struct Hit(var crit: Bool, var damage: Int, let team: Bool)")
        let hit = RayoType.named(.structure(StructID(module: .main, index: 0, name: "Hit")))
        #expect(table.layout(of: .array(count: 3, element: hit)) == Layout(size: 48, alignment: 8))
        #expect(table.layout(of: .array(count: 3, element: .bool)) == Layout(size: 3, alignment: 1))
        #expect(table.layout(of: .array(count: 2, element: .array(count: 3, element: .int))) ==
            Layout(size: 48, alignment: 8))
        #expect(table.layout(of: .array(count: 0, element: .int)) == Layout(size: 0, alignment: 8))
    }

    @Test func `an array field is laid out as its array is, among the struct's fields`() throws {
        // `bits`, of 3 bytes aligned to 1, comes after `counts`, of 16 bytes aligned to 8, and pads the struct to 24.
        let layout = try layout(of: "S", in: types("struct S(var bits: [3 of Bool], var counts: [2 of Int])"))
        #expect(layout.layoutOrder == [1, 0])
        #expect(layout.fieldOffsets == [16, 0])
        #expect(layout.layout == Layout(size: 24, alignment: 8))
    }

    @Test func `a struct's layout is kept once it is worked out, with those of the structs its fields hold`() throws {
        // `Other` lies in neither `Outer` nor `Hit`, so asking for `Outer` doesn't lay it out.
        let table = try types("""
            struct Outer(var hit: Hit)
            struct Hit(var crit: Bool, var damage: Int, let team: Bool)
            struct Other(var count: Int)
            """)
        let outer = StructID(module: .main, index: 0, name: "Outer")
        let hit = StructID(module: .main, index: 1, name: "Hit")

        _ = table.layout(of: .named(.structure(outer)))
        #expect(table.laidOut == [outer, hit])
    }
}

/// The types of the program `declarations` make, after an empty `main`.
private func types(_ declarations: consuming String) throws -> TypeTable {
    // Check the program, which must have no error.
    let file = parseSource("func main() {}\n" + declarations).file
    let checked = Checker.check(.init([file]), seeing: .init([standInPrelude], named: .std), for: .host)
    #expect(checked.diagnostics.isEmpty)
    return checked.module.types
}

/// The layout of the struct `name` among `table`'s types.
private func layout(of name: borrowing String, in table: borrowing TypeTable) throws -> StructLayout {
    // A struct's ID is its place among the types, none of which failed.
    let (name, types) = (copy name, table.declared)
    let index = try #require(types.firstIndex { $0.name == name })
    return table.structLayout(of: StructID(module: .main, index: index, name: name))
}
