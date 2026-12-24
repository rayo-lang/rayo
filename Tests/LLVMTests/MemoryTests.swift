import LLVM
import Testing

struct MemoryTests {
    @Test func `a stack slot holds what is stored to it, each access aligned as it is told`() throws {
        let bench = Workbench()
        let function = bench.function(named: "f", returning: bench.int64, taking: [bench.int64])
        let slot = bench.builder.allocate(bench.int64, alignment: 8)
        bench.builder.store(function.parameter(at: 0), to: slot, alignment: 8)
        bench.builder.return(bench.builder.load(bench.int64, from: slot, alignment: 4))

        try bench.module.verify()
        #expect(function.text.contains("""
              %1 = alloca i64, align 8
              store i64 %0, ptr %1, align 8
              %2 = load i64, ptr %1, align 4
              ret i64 %2
            """))
    }

    @Test func `a stack slot's life starts and ends where calls of LLVM's lifetime markers say`() throws {
        let bench = Workbench()
        let function = bench.function(named: "f", returning: bench.int64, taking: [bench.int64])
        let slot = bench.builder.allocate(bench.int64, alignment: 8)
        bench.builder.startLife(of: slot)
        bench.builder.store(function.parameter(at: 0), to: slot, alignment: 8)
        let value = bench.builder.load(bench.int64, from: slot, alignment: 8)
        bench.builder.endLife(of: slot)
        bench.builder.return(value)

        try bench.module.verify()
        #expect(function.text.contains("""
              %1 = alloca i64, align 8
              call void @llvm.lifetime.start.p0(ptr %1)
              store i64 %0, ptr %1, align 8
              %2 = load i64, ptr %1, align 8
              call void @llvm.lifetime.end.p0(ptr %1)
              ret i64 %2
            """))
    }

    @Test func `a global's pointer is what code loads its value through`() throws {
        let bench = Workbench()
        let limit = bench.module.addGlobal(named: "limit", initializer: bench.int64.constant(10))
        let function = bench.function(named: "f", returning: bench.int64)
        bench.builder.return(bench.builder.load(bench.int64, from: limit.pointer, alignment: 8))

        try bench.module.verify()
        #expect(function.text.contains("%0 = load i64, ptr @limit, align 8\n"))
    }

    @Test func `memory is copied between two pointers by a call of memcpy, of a constant size`() throws {
        let bench = Workbench()
        let pointer = bench.context.pointerType
        let function = bench.function(named: "f", returning: bench.context.voidType, taking: [pointer, pointer])
        let destination = try #require(PointerValue(function.parameter(at: 0)))
        let source = try #require(PointerValue(function.parameter(at: 1)))
        bench.builder.copyMemory(to: destination, from: source, size: 24, alignment: 8)
        bench.builder.returnVoid()

        try bench.module.verify()
        let copy = "call void @llvm.memcpy.p0.p0.i64(ptr align 8 %0, ptr align 8 %1, i64 24, i1 false)"
        #expect(function.text.contains(copy))
    }

    @Test func `memory that may overlap is copied between two pointers by a call of memmove`() throws {
        let bench = Workbench()
        let pointer = bench.context.pointerType
        let function = bench.function(named: "f", returning: bench.context.voidType, taking: [pointer, pointer])
        let destination = try #require(PointerValue(function.parameter(at: 0)))
        let source = try #require(PointerValue(function.parameter(at: 1)))
        bench.builder.moveMemory(to: destination, from: source, size: 24, alignment: 8)
        bench.builder.returnVoid()

        try bench.module.verify()
        let move = "call void @llvm.memmove.p0.p0.i64(ptr align 8 %0, ptr align 8 %1, i64 24, i1 false)"
        #expect(function.text.contains(move))
    }

    @Test func `an element's pointer points at its index among the elements that a pointer points to`() throws {
        // Build a function that loads the element at an index that it takes.
        let bench = Workbench()
        let function = bench.function(
            named: "f",
            returning: bench.int64,
            taking: [bench.context.pointerType, bench.int64],
        )
        let elements = try #require(PointerValue(function.parameter(at: 0)))
        let index = parameter(1, of: function, as: I64.self)
        let element = bench.builder.elementPointer(to: index, of: bench.int64, at: elements)
        bench.builder.return(bench.builder.load(bench.int64, from: element, alignment: 8))

        // It loads from the pointer moved on by the index.
        try bench.module.verify()
        #expect(function.text.contains("""
              %2 = getelementptr inbounds i64, ptr %0, i64 %1
              %3 = load i64, ptr %2, align 8
            """))
    }

    @Test func `two pointers compare by their addresses`() throws {
        let bench = Workbench()
        let pointer = bench.context.pointerType
        let function = bench.function(named: "f", returning: bench.bool, taking: [pointer, pointer])
        let left = try #require(PointerValue(function.parameter(at: 0)))
        let right = try #require(PointerValue(function.parameter(at: 1)))
        bench.builder.return(bench.builder.compare(.notEqual, left, right))

        try bench.module.verify()
        #expect(function.text.contains("%2 = icmp ne ptr %0, %1\n"))
    }

    @Test func `a pointer's address is an integer of the width it is asked for`() throws {
        let bench = Workbench()
        let function = bench.function(named: "f", returning: bench.int64, taking: [bench.context.pointerType])
        let pointer = try #require(PointerValue(function.parameter(at: 0)))
        bench.builder.return(bench.builder.address(of: pointer, as: bench.int64))

        try bench.module.verify()
        #expect(function.text.contains("%1 = ptrtoint ptr %0 to i64\n"))
    }

    @Test func `a pointer converts to a pointer value, and an integer doesn't`() {
        let bench = Workbench()
        let function = bench.function(
            named: "f",
            returning: bench.context.voidType,
            taking: [bench.context.pointerType, bench.int64],
        )

        #expect(PointerValue(function.parameter(at: 0)) != nil)
        #expect(PointerValue(function.parameter(at: 1)) == nil)
    }

    @Test func `the builder says which block it adds instructions to`() {
        let bench = Workbench()
        let function = bench.function(named: "f", returning: bench.context.voidType)
        let next = bench.context.appendBlock(named: "next", to: function)
        bench.builder.position(atEndOf: next)

        #expect(bench.builder.insertionBlock == next)
    }
}
