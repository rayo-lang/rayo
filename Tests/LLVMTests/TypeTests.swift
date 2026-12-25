import LLVM
import Testing

struct TypeTests {
    @Test func `an integer of one bit converts to a condition, and one of any other width doesn't`() {
        // Make a type of eight bits, beside the bench's of one and 64.
        let bench = Workbench()
        let int8 = bench.context.typeMaker.integerType(bitWidth: 8)

        // Only the one-bit integer says whether something holds.
        #expect(Condition(bench.bool.constant(1)) != nil)
        #expect(Condition(int8.constant(1)) == nil)
        #expect(Condition(bench.int64.constant(1)) == nil)
    }

    @Test func `a value that is no integer converts to no integer, and to no condition`() {
        // Make an array of bytes, and a struct of one bit.
        let bench = Workbench()
        let bytes = bench.context.constant(bytes: Array("hi".utf8))
        let bit = bench.context.structType(of: [bench.bool]).poison

        // Neither handle takes one, though they hold integers.
        #expect(IntValue(bytes) == nil)
        #expect(IntValue(bit) == nil)
        #expect(Condition(bit) == nil)
    }

    @Test(arguments: [1, 8, 32, 64])
    func `an integer value of any width converts to an integer whose width it carries`(width: Int) throws {
        // Make an integer of the width, and convert it.
        let bench = Workbench()
        let type = bench.context.typeMaker.integerType(bitWidth: width)
        let value = try #require(IntValue(type.constant(1)))

        // The value and its type both give the width.
        #expect(value.bitWidth == width)
        #expect(type.bitWidth == width)
        #expect(type.anyType.text == "i\(width)")
    }

    @Test func `a struct or an array converts to an aggregate, and an integer doesn't`() {
        let bench = Workbench()
        let pair = bench.context.typeMaker.makeStructType(named: "Pair")
        pair.setFields([bench.int64, bench.bool], packed: false)
        let function = bench.function(named: "f", returning: bench.context.voidType, taking: [pair])

        #expect(AggregateValue(function.parameter(at: 0)) != nil)
        #expect(AggregateValue(bench.context.constant(bytes: Array("hi".utf8))) != nil)
        #expect(AggregateValue(bench.int64.constant(1)) == nil)
    }

    @Test func `a type says what LLVM IR writes it as`() {
        // Make a packed struct.
        let bench = Workbench()
        let pair = bench.context.typeMaker.makeStructType(named: "Pair")
        pair.setFields([bench.int64, bench.bool], packed: true)
        let int8 = bench.context.typeMaker.integerType(bitWidth: 8)

        // A type gives its text, and a function's type the types it is made of.
        #expect(bench.int64.anyType.text == "i64")
        #expect(bench.context.voidType.isVoid)
        #expect(bench.context.typeMaker.arrayType(of: int8, count: 3).text == "[3 x i8]")
        #expect(pair.anyType.text == "%Pair = type <{ i64, i1 }>")
        #expect(bench.context.functionType(returning: pair, taking: [bench.int64]).parameters == [bench.int64.anyType])
        #expect(bench.context.functionType(returning: pair, taking: [bench.int64]).result == pair.anyType)
    }

    @Test func `a struct's fields are laid out packed or padded, as it is given them`() throws {
        let bench = Workbench()
        let packed = bench.context.typeMaker.makeStructType(named: "Packed")
        packed.setFields([bench.int64, bench.bool], packed: true)
        let padded = bench.context.typeMaker.makeStructType(named: "Padded")
        padded.setFields([bench.int64, bench.bool], packed: false)
        _ = bench.function(named: "f", returning: bench.context.voidType, taking: [packed, padded])
        bench.builder.returnVoid()

        try bench.module.verify()
        #expect(bench.module.text.contains("%Packed = type <{ i64, i1 }>\n%Padded = type { i64, i1 }\n"))
    }

    @Test func `a literal struct has no name, and is written by its fields`() throws {
        let bench = Workbench()
        let pair = bench.context.structType(of: [bench.bool, bench.int64])
        let function = bench.function(named: "f", returning: pair, taking: [bench.bool, bench.int64])
        let withFlag = bench.builder.insertValue(function.parameter(at: 0), into: pair.poison, at: 0)
        bench.builder.return(bench.builder.insertValue(function.parameter(at: 1), into: withFlag, at: 1))

        try bench.module.verify()
        #expect(pair.anyType.text == "{ i1, i64 }")
    }

    @Test func `a type maker keeps its context alive while it is held`() {
        // The context the maker came from is out of reach by the time the maker is used.
        let maker = Context().typeMaker
        let pair = maker.makeStructType(named: "Pair")
        #expect(pair.anyType.text == "%Pair = type opaque")
    }

    @Test func `a pointer's type is LLVM's one opaque pointer type`() {
        #expect(Workbench().context.pointerType.text == "ptr")
    }
}
